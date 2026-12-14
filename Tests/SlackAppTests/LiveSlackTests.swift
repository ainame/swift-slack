#if SocketMode && Events && WebAPI_Chat && WebAPI_Auth && HummingbirdHTTPAdapter
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import SlackApp
import SlackClient
import Testing

// Run only with dedicated test apps. See Tests/LiveSlack.md.
struct LiveSlackTests {
    private enum Failure: Error {
        case transport, configuration, authentication, serverStopped, timeout, post, delivery, cleanup
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SLACK_E2E_MODE"] != nil))
    func liveDelivery() async throws {
        let env = ProcessInfo.processInfo.environment
        let configuration = Slack.Configuration.fromEnvironment()
        guard configuration.token != nil else { throw Failure.configuration }
        let (challenges, verified) = AsyncStream<Void>.makeStream()
        let mode: SlackApp.Mode
        let handshakeOnly = env["SLACK_E2E_MODE"] == "hello"
        switch env["SLACK_E2E_MODE"] {
        case "hello", "socket":
            guard configuration.appToken != nil else { throw Failure.configuration }
            mode = .socketMode(options: [])
        case "http", "verify":
            guard configuration.signingSecret != nil else { throw Failure.configuration }
            mode = .http(VerificationAdapter(verified: verified))
        default: throw Failure.configuration
        }

        let channel = env["SLACK_E2E_CHANNEL"] ?? ""
        guard handshakeOnly || env["SLACK_E2E_MODE"] == "verify" || !channel.isEmpty else { throw Failure.configuration }
        let marker = "swift-slack-e2e-\(UUID())"
        let (events, received) = AsyncStream<String>.makeStream()
        let (clients, prepared) = AsyncStream<Slack>.makeStream()
        let logs = LogRecorder()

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
                let app = SlackApp(configuration: configuration, router: router, mode: mode, logger: logs.makeLogger())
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
                    try await logs.waitForSocketHello()
                case .http:
                    let url = URL(string: "http://127.0.0.1:18080/healthz")!
                    while true {
                        try Task.checkCancellation()
                        if let (_, response) = try? await URLSession.shared.data(from: url),
                           (response as? HTTPURLResponse)?.statusCode == 200 { break }
                        try await Task.sleep(for: .milliseconds(100))
                    }
                }
                if handshakeOnly { return }
                if env["SLACK_E2E_MODE"] == "verify" {
                    var challenge = challenges.makeAsyncIterator()
                    guard await challenge.next() != nil else { throw CancellationError() }
                    // Let Hummingbird flush the response before cancelling the server.
                    try await Task.sleep(for: .seconds(1))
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
