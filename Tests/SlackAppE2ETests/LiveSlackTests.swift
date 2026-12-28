#if SocketMode && Events && WebAPI_Chat && WebAPI_Auth && WebAPI_Functions && HummingbirdHTTPAdapter
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Logging
import SlackApp
import SlackClient
import Testing

// Run only with dedicated test apps. See Tests/LiveSlack.md.
struct LiveSlackTests {
    private enum Failure: Error {
        case missing(String)
        case transport, configuration, authentication, serverStopped, timeout, post, delivery, cleanup, webhook
    }

    /// The workflow in Tests/LiveSlack.md runs this step twice and passes the outputs of the first run to the second.
    private enum LiveStep: SlackFunction {
        static let callbackId = "swift_slack_e2e"

        struct Inputs: Decodable {
            let marker: String
            let run: Int
            let score: Double
        }

        struct Outputs: Encodable {
            let marker: String
            let run: Int
            let score: Double
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SLACK_E2E_MODE"] != nil))
    func `live delivery`() async throws {
        let env = ProcessInfo.processInfo.environment
        func required(_ key: String) throws -> String {
            guard let value = env[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
                throw Failure.missing(key)
            }
            return value
        }

        let selection = try required("SLACK_E2E_MODE")
        let (challenges, verified) = AsyncStream<Void>.makeStream()
        let mode: SlackApp.Mode
        let configuration: Slack.Configuration
        switch selection {
        case "hello", "socket", "step":
            configuration = try .init(
                appToken: required("SLACK_E2E_APP_TOKEN"),
                token: required("SLACK_E2E_SOCKET_BOT_TOKEN"),
            )
            mode = .socketMode(configuration: .init(autoReconnectWhenDisconnected: false, recoverFromAppError: false))
        case "http", "verify":
            configuration = try .init(
                token: required("SLACK_E2E_HTTP_BOT_TOKEN"),
                signingSecret: required("SLACK_E2E_SIGNING_SECRET"),
            )
            mode = .http(VerificationAdapter(verified: verified))
        default: throw Failure.configuration
        }
        let channel = try ["socket", "http"].contains(selection) ? required("SLACK_E2E_CHANNEL") : ""
        let webhook = try selection == "step" ? URL(string: required("SLACK_E2E_STEP_WEBHOOK_URL")) : nil
        if selection == "step", webhook == nil {
            throw Failure.configuration
        }
        let marker = "swift-slack-e2e-\(UUID())"
        let (events, received) = AsyncStream<String>.makeStream()
        let (steps, finalStep) = AsyncStream<Bool>.makeStream()
        let (clients, prepared) = AsyncStream<Slack>.makeStream()
        let (hellos, hello) = AsyncStream<Void>.makeStream()
        let logger = Logger(label: "SlackAppE2ETests") { _ in SocketHelloHandler(hello: hello) }

        try await withThrowingTaskGroup(of: Void.self) { group in
            defer { group.cancelAll() }
            group.addTask {
                let router = Router()
                router.onEvent(MessageEvent.self) { _, _, event in
                    if event.channel == channel, event.text == marker, let ts = event.ts {
                        received.yield(ts)
                    }
                }
                router.onEvent(MessageBotEvent.self) { _, _, event in
                    if event.channel == channel, event.text == marker, let ts = event.ts {
                        received.yield(ts)
                    }
                }
                router.onFunction(LiveStep.self) { _, inputs in
                    guard inputs.marker == marker else { return .deferred }
                    if inputs.run > 1 {
                        finalStep.yield(inputs.run == 2 && inputs.score == 13.6)
                    }
                    return .complete(.init(marker: inputs.marker, run: inputs.run + 1, score: inputs.score + 0.5))
                }
                let app = SlackApp(configuration: configuration, router: router, mode: mode, logger: logger)
                try await app.run { slack in
                    guard try await slack.client.authTest().ok.body.json.ok else { throw Failure.authentication }
                    prepared.yield(slack)
                }
                throw Failure.serverStopped
            }
            group.addTask {
                try await Task.sleep(for: .seconds(45))
                throw Failure.timeout
            }
            group.addTask {
                var iterator = clients.makeAsyncIterator()
                guard let slack = await iterator.next() else { throw CancellationError() }
                switch mode {
                case .socketMode:
                    var iterator = hellos.makeAsyncIterator()
                    guard await iterator.next() != nil else { throw CancellationError() }
                case .http:
                    let url = URL(string: "http://127.0.0.1:18080/healthz")!
                    while true {
                        try Task.checkCancellation()
                        if let (_, response) = try? await URLSession.shared.data(from: url),
                           (response as? HTTPURLResponse)?.statusCode == 200 {
                            break
                        }
                        try await Task.sleep(for: .milliseconds(100))
                    }
                }
                if selection == "hello" {
                    return
                }
                if selection == "verify" {
                    var challenge = challenges.makeAsyncIterator()
                    guard await challenge.next() != nil else { throw CancellationError() }
                    // Let Hummingbird flush the response before cancelling the server.
                    try await Task.sleep(for: .seconds(1))
                    return
                }
                if let webhook {
                    var request = URLRequest(url: webhook)
                    request.httpMethod = "POST"
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.httpBody = try JSONEncoder().encode(["marker": marker])
                    let (_, response) = try await URLSession.shared.data(for: request)
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.webhook }
                    var iterator = steps.makeAsyncIterator()
                    guard await iterator.next() == true else { throw Failure.delivery }
                    // Let the second run report its result before cancelling the app.
                    try await Task.sleep(for: .seconds(2))
                    return
                }
                let client = await slack.client
                let post = try await client.chatPostMessage(body: .json(.init(channel: channel, text: marker))).ok.body.json
                guard post.ok, let ts = post.ts else { throw Failure.post }
                var iteratorEvents = events.makeAsyncIterator()
                let delivered = await iteratorEvents.next()
                // Cleanup must still run when the deadline cancels the event wait.
                try await Task {
                    let deletion = try await client.chatDelete(body: .json(.init(channel: channel, ts: ts))).ok.body.json
                    guard deletion.ok else { throw Failure.cleanup }
                }.value
                guard delivered == ts else { throw Failure.delivery }
            }
            do {
                try await group.next()
            } catch let failure as Failure {
                throw failure
            } catch {
                // Transport errors can include credentials or the temporary WebSocket URL.
                throw Failure.transport
            }
        }
    }
}

// Signal readiness without retaining request bodies, tokens or other log messages.
private struct SocketHelloHandler: LogHandler {
    let hello: AsyncStream<Void>.Continuation
    var metadata: Logger.Metadata = [:]
    var logLevel: Logger.Level = .info

    subscript(metadataKey key: String) -> Logger.Metadata.Value? {
        get { metadata[key] }
        set { metadata[key] = newValue }
    }

    func log(event: LogEvent) {
        if event.message.description.hasPrefix("SocketModeHelloMessage(") {
            hello.yield(())
            hello.finish()
        }
    }
}

private struct VerificationAdapter: HTTPServerAdapter {
    let verified: AsyncStream<Void>.Continuation

    func run(handler: @escaping HTTPServerHandler) async throws {
        let server = HummingbirdAdapter(hostname: "127.0.0.1", port: 18080)
        try await server.run { request, data in
            let result = try await handler(request, data)
            if result.response.status == .ok, let body = result.body,
               let response = try? JSONDecoder().decode([String: String].self, from: body),
               let challenge = response["challenge"], !challenge.isEmpty {
                verified.yield(())
            }
            return result
        }
    }
}
#endif
