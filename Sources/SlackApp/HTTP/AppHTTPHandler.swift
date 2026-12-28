import Foundation
import HTTPTypes
import Logging
import SlackBlockKit
import SlackClient

/// The response to an event, interaction or slash command, sent once: the first acknowledgement, or a 500 when the
/// handler ends without one. With `processBeforeResponse`, the acknowledgement is held until the handler ends, and a 500
/// replaces it if the handler throws.
private actor HTTPReply {
    typealias Response = (response: HTTPResponse, body: Foundation.Data?)

    private let processBeforeResponse: Bool
    private var heldResponse: Response?
    private var isSent = false
    /// Carries the one response to the request's task. Either side can come first: the stream keeps a response until
    /// `response()` asks for it.
    private let (responses, continuation) = AsyncStream<Response>.makeStream()

    init(processBeforeResponse: Bool) {
        self.processBeforeResponse = processBeforeResponse
    }

    /// Succeeds even when the request has stopped waiting, so that the handler can go on with its work.
    func acknowledge(json: Foundation.Data? = nil) throws {
        guard !isSent, heldResponse == nil else {
            throw Slack.Error.genericError("ack() already called")
        }
        var response = HTTPResponse(status: .ok)
        if json != nil {
            response.headerFields[.contentType] = "application/json"
        }
        if processBeforeResponse {
            heldResponse = (response, json)
        } else {
            send((response, json))
        }
    }

    /// Sends the held acknowledgement, or a 500 if there was no acknowledgement, unless a response has been sent.
    func sendIfNeeded() {
        guard !isSent else { return }
        send(heldResponse ?? (HTTPResponse(status: .internalServerError), nil))
    }

    /// Sends a 500 in place of a held acknowledgement, unless a response has been sent.
    func sendErrorIfNeeded() {
        guard !isSent else { return }
        send((HTTPResponse(status: .internalServerError), nil))
    }

    private func send(_ response: Response) {
        isSent = true
        continuation.yield(response)
        continuation.finish()
    }

    /// Waits for the response. Call it once. Throws `CancellationError` if the request's task is cancelled while there
    /// is no response yet.
    nonisolated func response() async throws -> Response {
        for await response in responses {
            return response
        }
        throw CancellationError()
    }
}

/// Responds to the requests of an HTTP app, and runs its handlers. Create one for each run of the server.
///
/// The adapter calls `handle` for each request. A handler may go on after its request has been answered, so it can't
/// run in the request's task. `handle` wraps it in an operation and sends it through `operations` to `run`, which
/// runs it in the app's task group.
struct AppHTTPHandler {
    typealias Operation = @Sendable () async -> Void

    /// Headers that Slack adds when it retries an Events API request.
    private static let retryNumField = HTTPField.Name("X-Slack-Retry-Num")!
    private static let retryReasonField = HTTPField.Name("X-Slack-Retry-Reason")!

    private static let contentTypeField = HTTPField.Name.contentType

    private struct JSONEnvelope: Decodable {
        let type: String
        let challenge: String?
    }

    private struct ViewAckPayload: Encodable {
        let responseAction: String
        let view: View?

        private enum CodingKeys: String, CodingKey {
            case responseAction = "response_action"
            case view
        }
    }

    private struct ErrorAckPayload: Encodable {
        let responseAction: String
        let errors: [String: String]

        private enum CodingKeys: String, CodingKey {
            case responseAction = "response_action"
            case errors
        }
    }

    private let slack: Slack
    private let router: Router.FixedRouter
    private let modeConfiguration: HTTPModeConfiguration
    private let appLogger: Logger?
    private let operations: AsyncStream<Operation>
    private let continuation: AsyncStream<Operation>.Continuation
    private let jsonDecoder = JSONDecoder()
    private let jsonEncoder = JSONEncoder()

    init(slack: Slack, router: Router.FixedRouter, configuration: HTTPModeConfiguration = .init(), appLogger: Logger? = nil) {
        self.slack = slack
        self.router = router
        modeConfiguration = configuration
        self.appLogger = appLogger
        (operations, continuation) = AsyncStream.makeStream()
    }

    /// Serves requests through `adapter`, and returns when the server and every operation have finished. If the server
    /// throws, cancels the operations that are still running.
    func run(with adapter: any HTTPServerAdapter) async throws {
        try await withTaskCancellationHandler {
            try await withThrowingDiscardingTaskGroup { group in
                group.addTask {
                    defer { continuation.finish() }
                    try await adapter.run(handler: handle)
                }
                // Run every operation, even after a cancellation, because a request may be waiting for its result. The
                // stream still delivers what it has buffered, and `addTask` works in a cancelled group.
                for await operation in operations {
                    group.addTask { await operation() }
                }
            }
        } onCancel: {
            // Refuse new operations at once, so that Slack gets a 503 and delivers events again. The loop above notices a
            // cancellation only while it waits.
            continuation.finish()
        }
    }

    /// Hands `operation` to `run`. Returns `false` if the app no longer accepts work.
    func enqueue(_ operation: @escaping Operation) -> Bool {
        if case .enqueued = continuation.yield(operation) {
            true
        } else {
            false
        }
    }

    private func handle(_ request: HTTPRequest, body: Foundation.Data) async throws -> (response: HTTPResponse, body: Foundation.Data?) {
        let logger = await slack.logger

        let configuration = await slack.clientConfiguration
        let verifier = HTTPRequestVerifier(signingSecret: configuration.signingSecret ?? "")

        do {
            try verifier.verify(headerFields: request.headerFields, body: body)
        } catch {
            logger.warning("Rejected Slack HTTP request due to failed signature verification")
            return (HTTPResponse(status: .unauthorized), nil)
        }

        if let response = try await handleJSONRequestIfNeeded(request, body: body, configuration: configuration) {
            return response
        }

        if let response = try await handleFormRequestIfNeeded(request, body: body) {
            return response
        }

        return (HTTPResponse(status: .unsupportedMediaType), nil)
    }

    private func handleJSONRequestIfNeeded(
        _ request: HTTPRequest,
        body: Foundation.Data,
        configuration _: Slack.Configuration,
    ) async throws -> (response: HTTPResponse, body: Foundation.Data?)? {
        guard contentType(of: request.headerFields)?.starts(with: "application/json") == true else {
            return nil
        }

        let logger = await slack.logger
        let envelope: JSONEnvelope
        do {
            envelope = try jsonDecoder.decode(JSONEnvelope.self, from: body)
        } catch {
            logger.warning("Ignoring malformed Slack JSON request after successful signature verification")
            return (HTTPResponse(status: .ok), nil)
        }

        switch envelope.type {
        case "url_verification":
            let data = try jsonEncoder.encode(["challenge": envelope.challenge ?? ""])
            return (
                HTTPResponse(
                    status: .ok,
                    headerFields: HTTPFields([HTTPField(name: .contentType, value: "application/json")]),
                ),
                data,
            )
        case "event_callback":
            #if Events
            let payload: EventsApiEnvelope<Event>
            do {
                payload = try jsonDecoder.decode(EventsApiEnvelope<Event>.self, from: body)
            } catch {
                logger.warning("Ignoring malformed Slack event_callback request after successful signature verification")
                return (HTTPResponse(status: .ok), nil)
            }
            return try await dispatchEvent(
                .event(payload),
                retryNum: request.headerFields[Self.retryNumField].flatMap { Int($0) },
                retryReason: request.headerFields[Self.retryReasonField],
            )
            #else
            return (HTTPResponse(status: .notImplemented), nil)
            #endif
        case "app_rate_limited":
            return (HTTPResponse(status: .ok), nil)
        default:
            (appLogger ?? logger).warning("Ignoring unsupported Slack JSON request type: \(envelope.type)")
            return (HTTPResponse(status: .ok), nil)
        }
    }

    private func handleFormRequestIfNeeded(
        _ request: HTTPRequest,
        body: Foundation.Data,
    ) async throws -> (response: HTTPResponse, body: Foundation.Data?)? {
        guard contentType(of: request.headerFields)?.starts(with: "application/x-www-form-urlencoded") == true else {
            return nil
        }

        let values = Self.decodeFormBody(body)

        if let payloadString = values["payload"] {
            let payload = try jsonDecoder.decode(InteractiveEnvelope.self, from: Foundation.Data(payloadString.utf8))
            return try await dispatchRequest(.interactive(payload))
        }

        let json = try JSONSerialization.data(withJSONObject: values, options: [])
        let payload = try jsonDecoder.decode(SlashCommandsPayload.self, from: json)
        return try await dispatchRequest(.slashCommand(payload))
    }

    #if Events
    /// Acknowledges the event itself, because event handlers have no `ack()`. By default, this responds without waiting for
    /// the handler, so that a slow one doesn't make Slack deliver the event again.
    private func dispatchEvent(
        _ request: Request,
        retryNum: Int?,
        retryReason: String?,
    ) async throws -> (response: HTTPResponse, body: Foundation.Data?) {
        let client = await request.client(from: slack)
        let transport = await slack.transport
        let logger = await slack.logger
        let runtimeLogger = appLogger ?? logger
        let respond = Respond(transport: transport, logger: logger)
        let say = Say(client: client, logger: logger)

        let context = SlackApp.EventContext(
            client: client,
            logger: runtimeLogger,
            respond: respond,
            say: say,
            retryNum: retryNum,
            retryReason: retryReason,
        )
        let reply = HTTPReply(processBeforeResponse: modeConfiguration.processBeforeResponse)
        try await reply.acknowledge()
        let accepted = enqueue {
            do {
                _ = try await router.dispatch(context: .event(context), request: request)
                await reply.sendIfNeeded()
            } catch {
                // Log only the type: a `ClientError` describes the whole request, including message text.
                runtimeLogger.error("Failed to process Slack event request: \(type(of: error))")
                await reply.sendErrorIfNeeded()
            }
        }
        return accepted ? try await reply.response() : rejectRequest(logger: runtimeLogger)
    }
    #endif

    /// By default, responds when the handler acknowledges the request, or when it ends without doing so.
    private func dispatchRequest(_ request: Request) async throws -> (response: HTTPResponse, body: Foundation.Data?) {
        let client = await request.client(from: slack)
        let transport = await slack.transport
        let logger = await slack.logger
        let runtimeLogger = appLogger ?? logger
        let respond = Respond(transport: transport, logger: logger)
        let say = Say(client: client, logger: logger)
        let reply = HTTPReply(processBeforeResponse: modeConfiguration.processBeforeResponse)
        let context = SlackApp.Context(
            client: client,
            logger: runtimeLogger,
            respond: respond,
            say: say,
            ack: Ack(
                basicHandler: {
                    try await reply.acknowledge()
                },
                viewHandler: { responseAction, view in
                    let data = try jsonEncoder.encode(ViewAckPayload(responseAction: responseAction, view: view))
                    try await reply.acknowledge(json: data)
                },
                errorHandler: { errors in
                    let data = try jsonEncoder.encode(ErrorAckPayload(responseAction: "errors", errors: errors))
                    try await reply.acknowledge(json: data)
                },
                optionsHandler: { response in
                    try await reply.acknowledge(json: jsonEncoder.encode(response))
                },
            ),
            functionExecution: request.functionExecution,
        )
        let accepted = enqueue {
            do {
                let matched = try await router.dispatch(context: .request(context), request: request)
                if !matched {
                    // Acknowledge a request that no handler matched. This throws if `onUnmatched` already did.
                    try? await reply.acknowledge()
                }
                await reply.sendIfNeeded()
            } catch {
                runtimeLogger.error("Failed to process Slack HTTP request: \(type(of: error))")
                await reply.sendErrorIfNeeded()
            }
        }
        return accepted ? try await reply.response() : rejectRequest(logger: runtimeLogger)
    }

    /// Responds with a 503 when the app no longer accepts work.
    private func rejectRequest(logger: Logger) -> (response: HTTPResponse, body: Foundation.Data?) {
        logger.warning("Rejected Slack HTTP request because the app is shutting down")
        return (HTTPResponse(status: .serviceUnavailable), nil)
    }

    private func contentType(of headers: HTTPFields) -> String? {
        headers[values: Self.contentTypeField].first
    }

    private static func decodeFormBody(_ body: Foundation.Data) -> [String: String] {
        let query = String(decoding: body, as: UTF8.self)
        var result: [String: String] = [:]
        for part in query.split(separator: "&") {
            let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard let key = pair.first?.removingPercentEncoding else { continue }
            let value = pair.count == 2 ? (pair[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? pair[1]) : ""
            result[key] = value
        }
        return result
    }
}
