import Foundation
import Logging
import OpenAPIAsyncHTTPClient
import OpenAPIRuntime
import ServiceLifecycle
import SlackClient
#if SocketMode
import NIOCore
import NIOFoundationCompat
import WSClient
#endif

public final class SlackApp {
    public typealias Configuration = Slack.Configuration

    public enum Mode: Sendable {
        #if SocketMode
        /// Receives requests over a WebSocket connection.
        ///
        /// - Parameters:
        ///   - options: How the app handles disconnections and handler errors.
        ///   - pingInterval: How often to ping Slack. A connection that has not answered by the next ping is closed,
        ///     and replaced with ``SocketModeOptions/autoReconnectWhenDisconnected``. Must be greater than zero.
        ///   - logger: The logger for handlers. The logger of the `Slack` instance is used when omitted.
        case socketMode(
            options: SocketModeOptions = [.autoReconnectWhenDisconnected, .recoverFromAppError],
            pingInterval: Duration = .seconds(10),
            logger: Logger? = nil,
        )
        #endif
        /// Receives requests over HTTP.
        ///
        /// - Parameters:
        ///   - adapter: The server that receives the requests.
        ///   - processBeforeResponse: Whether to run the handler to its end before responding to Slack. `ack()` then only
        ///     decides the response, which is sent when the handler returns, so the whole handler has to finish within
        ///     three seconds. If the handler throws, Slack gets a 500, even after an `ack()`. Work that the handler
        ///     starts in a `Task` of its own is not waited for. Bolt for JavaScript and Python have the same option.
        case http(_ adapter: any HTTPServerAdapter, processBeforeResponse: Bool = false)
    }

    public struct EventContext: Sendable {
        public let client: APIProtocol
        public let logger: Logger
        public let respond: Respond
        public let say: Say
        /// How many times Slack has retried delivering this event, or `nil` for the first delivery.
        /// Slack retries when the app did not acknowledge the event in time or, with `processBeforeResponse`, when the
        /// handler threw. The first delivery may not have been handled, so check the event ID before you skip a retry.
        public let retryNum: Int?
        /// Why Slack retried this event, such as `http_timeout`, or `nil` for the first delivery.
        public let retryReason: String?

        init(
            client: APIProtocol,
            logger: Logger,
            respond: Respond,
            say: Say,
            retryNum: Int? = nil,
            retryReason: String? = nil,
        ) {
            self.client = client
            self.logger = logger
            self.respond = respond
            self.say = say
            self.retryNum = retryNum
            self.retryReason = retryReason
        }
    }

    public struct Context: Sendable {
        public let client: APIProtocol
        public let logger: Logger
        public let respond: Respond
        public let say: Say
        public let ack: Ack
        /// The custom step that the request originates from, if any.
        var functionExecution: FunctionExecutionReference?
    }

    private let slack: Slack
    private let router: Router.FixedRouter
    private let mode: Mode

    public init(slack: Slack, router: Router, mode: Mode) {
        self.slack = slack
        self.router = .init(from: router)
        self.mode = mode
    }

    public convenience init(
        serverURL: URL = URL(string: "https://slack.com/api")!,
        configuration: Configuration = .init(),
        router: Router,
        mode: Mode,
        logger: Logger? = nil,
        middlewares: [any ClientMiddleware] = [],
    ) {
        self.init(
            slack: Slack(
                serverURL: serverURL,
                transport: AsyncHTTPClientTransport(),
                middlewares: middlewares,
                logger: logger,
                configuration: configuration,
            ),
            router: router,
            mode: mode,
        )
    }

    public func run() async throws {
        try await run(preparing: nil)
    }

    public func run(preparing: (@Sendable (Slack) async throws -> Void)? = nil) async throws {
        if let preparing {
            try await preparing(slack)
        }

        switch mode {
        #if SocketMode
        case let .socketMode(options, pingInterval, logger):
            try await runSocketMode(options: options, pingInterval: pingInterval, appLogger: logger)
        #endif
        case let .http(adapter, processBeforeResponse):
            try await runHTTP(with: adapter, processBeforeResponse: processBeforeResponse)
        }
    }
}

#if SocketMode
extension SlackApp {
    private func runSocketMode(options: SocketModeOptions, pingInterval: Duration, appLogger: Logger?) async throws {
        precondition(pingInterval > .zero, "pingInterval must be greater than zero")
        let logger = await slack.logger

        try await withSocketModeHandlerSlots(limit: 64, queueLimit: 64) { [self] slots in
            let reconnection = SocketModeReconnection()
            // A graceful shutdown closes the connection. Opening another would only close it again.
            while !Task.isCancelled, !Task.isShuttingDownGracefully {
                do {
                    let url = try await slack.openSocketModeConnection()
                    try await runSocketModeConnection(
                        with: url,
                        slots: slots,
                        reconnection: reconnection,
                        pingInterval: pingInterval,
                        options: options,
                        appLogger: appLogger,
                    )
                    if !options.contains(.autoReconnectWhenDisconnected) {
                        return
                    }
                } catch {
                    let underlying = (error as? SocketModeOpenError)?.underlying ?? error
                    guard !Task.isCancelled,
                          options.contains(.autoReconnectWhenDisconnected),
                          let delay = await reconnection.delay(after: error) else {
                        throw underlying
                    }

                    // The description of a failed Web API call includes the request, so log only its type.
                    logger.warning("SocketMode connection failed: \(type(of: underlying)); reconnecting in \(delay)")
                    // A graceful shutdown ends the wait early, and then the loop.
                    try? await cancelWhenGracefulShutdown { try await Task.sleep(for: delay) }
                }
            }
        }
    }

    private func runSocketModeConnection(
        with url: String,
        slots: SocketModeHandlerSlots,
        reconnection: SocketModeReconnection,
        pingInterval: Duration,
        options: SocketModeOptions,
        appLogger: Logger?,
    ) async throws {
        let router = router
        let slack = slack
        let transport = await slack.transport
        let logger = await slack.logger
        let runtimeLogger = appLogger ?? logger

        let configuration = Self.socketModeConfiguration(pingInterval: pingInterval)
        let ws = WebSocketClient(url: url, configuration: configuration, logger: logger) { inbound, outbound, context in
            context.logger.info("SocketMode client connected")
            await reconnection.connected()

            for try await message in inbound.messages(maxSize: Self.socketModeMessageLimit) {
                guard case let .text(text) = message else { continue }

                let envelope = await Self.decodeSocketModeFrame(ByteBuffer(string: text), logger: logger) { envelopeId in
                    try await SocketModeAcknowledger.sendBasicAck(envelopeId: envelopeId, writer: outbound)
                }
                guard let envelope else { continue }

                let request = Self.request(from: envelope)
                let acknowledge: @Sendable () async throws -> Void = {
                    try await SocketModeAcknowledger.sendBasicAck(envelopeId: envelope.envelopeId, writer: outbound)
                }
                do {
                    let autoAck: (@Sendable () async throws -> Void)?
                    switch request {
                    case let .unsupported(type):
                        runtimeLogger.warning("Ignoring unsupported Socket Mode envelope type: \(type)")
                        try await acknowledge()
                        continue
                    #if Events
                    case .event:
                        autoAck = acknowledge
                    #endif
                    case .interactive, .slashCommand:
                        autoAck = nil
                    }

                    let accepted = try await slots.submit(acknowledge: autoAck) {
                        do {
                            let client = await request.client(from: slack)
                            switch request {
                            #if Events
                            case .event:
                                let context = EventContext(
                                    client: client,
                                    logger: runtimeLogger,
                                    respond: Respond(transport: transport, logger: logger),
                                    say: Say(client: client, logger: logger),
                                    retryNum: envelope.retryAttempt,
                                    retryReason: envelope.retryReason,
                                )
                                try await router.dispatch(context: .event(context), request: request)
                            #endif
                            case .interactive, .slashCommand:
                                try await SocketModeAcknowledger.dispatch(
                                    request,
                                    to: router,
                                    envelopeId: envelope.envelopeId,
                                    write: { text in try await outbound.write(.text(text)) },
                                ) { ack in
                                    Context(
                                        client: client,
                                        logger: runtimeLogger,
                                        respond: Respond(transport: transport, logger: logger),
                                        say: Say(client: client, logger: logger),
                                        ack: ack,
                                        functionExecution: request.functionExecution,
                                    )
                                }
                            case .unsupported:
                                break
                            }
                        } catch {
                            runtimeLogger.error("Socket Mode handler failed: \(type(of: error))")
                            if !options.contains(.recoverFromAppError) {
                                throw error
                            }
                        }
                    }
                    if !accepted {
                        runtimeLogger.warning("Socket Mode overloaded; leaving envelope unacknowledged")
                    }
                } catch {
                    try Task.checkCancellation()
                    runtimeLogger.error("Socket Mode acknowledgement failed: \(type(of: error))")
                    if !options.contains(.recoverFromAppError) {
                        throw error
                    }
                }
            }

            context.logger.info("SocketMode client disconnected")
        }

        try await ws.run()
    }

    private static func request(from envelope: SocketModeMessageEnvelope) -> Request {
        switch envelope.payload {
        case let .interactive(payload):
            .interactive(payload)
        case let .slashCommands(payload):
            .slashCommand(payload)
        #if Events
        case let .eventsApi(payload):
            .event(payload)
        #endif
        case let .unsupported(type):
            .unsupported(type)
        }
    }

    /// Slack envelopes can include complete messages and Block Kit payloads. WSClient's 16 KiB
    /// default rejects ordinary large events; retain a finite 1 MiB bound for incoming frames.
    static let socketModeMessageLimit = 1 << 20

    static func socketModeConfiguration(pingInterval: Duration) -> WebSocketClientConfiguration {
        // Without pings, a connection that a network change cut off without closing would look idle forever.
        .init(maxFrameSize: socketModeMessageLimit, autoPing: .enabled(timePeriod: pingInterval))
    }
}
#endif

extension SlackApp {
    private func runHTTP(with adapter: any HTTPServerAdapter, processBeforeResponse: Bool) async throws {
        try await AppHTTPHandler(slack: slack, router: router, processBeforeResponse: processBeforeResponse).run(with: adapter)
    }
}

#if SocketMode
extension SlackApp {
    /// Decodes one Socket Mode text frame and returns the envelope to dispatch, if any.
    ///
    /// A frame that fails to decode is logged and skipped instead of thrown, because a thrown error
    /// closes the WebSocket connection and stops the app. Acknowledgement matches HTTP mode: an
    /// `events_api` envelope whose `envelope_id` can still be read is acknowledged through `sendBasicAck`,
    /// so Slack does not retry it. Interactive requests and slash commands are left unacknowledged, so
    /// Slack shows the user an error instead of treating the request as handled, which would close a
    /// submitted modal. `hello` and `disconnect` frames are only logged, so failing to decode them changes
    /// nothing. A failed acknowledgement is logged; if the connection is broken, the frame loop ends on
    /// its own.
    static func decodeSocketModeFrame(
        _ buffer: ByteBuffer,
        logger: Logger,
        sendBasicAck: (String) async throws -> Void,
    ) async -> SocketModeMessageEnvelope? {
        let message: SocketModeMessage
        do {
            message = try JSONDecoder().decode(SocketModeMessage.self, from: buffer)
        } catch {
            let header = try? JSONDecoder().decode(SocketModeEnvelopeHeader.self, from: buffer)
            logger.error(
                "Parsing Socket Mode message failed (envelope_id: \(header?.envelopeId ?? "none"), type: \(header?._type ?? "unknown")): \(type(of: error))",
            )

            guard let header, let envelopeId = header.envelopeId else { return nil }
            guard header._type == "events_api" else {
                logger.warning("Not acknowledging Socket Mode envelope \(envelopeId) that failed to decode; Slack reports the failure")
                return nil
            }
            do {
                try await sendBasicAck(envelopeId)
            } catch {
                logger.error("Acknowledging Socket Mode envelope \(envelopeId) failed: \(type(of: error))")
            }
            return nil
        }

        switch message.body {
        case let .hello(hello):
            logger.info("\(hello)")
            return nil
        case let .disconnect(disconnect):
            logger.info("\(disconnect)")
            return nil
        case let .message(envelope):
            return envelope
        }
    }
}

/// The fields of a Socket Mode message used to log and acknowledge it when it fails to decode.
private struct SocketModeEnvelopeHeader: Decodable {
    let envelopeId: String?
    let _type: String?

    private enum CodingKeys: String, CodingKey {
        case envelopeId = "envelope_id"
        case _type = "type"
    }
}
#endif

extension SlackApp: Service {}
