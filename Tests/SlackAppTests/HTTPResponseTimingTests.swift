import Foundation
import HTTPTypes
@testable import SlackApp
import SlackClient
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Checks through the public API that Slack gets its response while the handler is still working.
struct HTTPResponseTimingTests {
    #if Events
    @Test func `an event is answered while its handler runs`() async throws {
        let handler = BlockedHandler()
        let router = Router()
        router.onEvent(MessageEvent.self) { _, _, _ in await handler.work() }

        try await expectEarlyResponse(from: router, to: SignedRequest.messageEvent(), handler: handler)
    }
    #endif

    #if Events && WebAPI_Functions
    @Test func `a custom step is answered while its handler runs`() async throws {
        enum Step: SlackFunction {
            static let callbackId = "step"
            struct Inputs: Decodable {}
            struct Outputs: Encodable {}
        }
        let handler = BlockedHandler()
        let router = Router()
        router.onFunction(Step.self) { _, _ in
            await handler.work()
            return .deferred
        }

        try await expectEarlyResponse(from: router, to: SignedRequest.functionExecuted(), handler: handler)
    }
    #endif

    @Test func `a slash command is answered when its handler acknowledges it`() async throws {
        let handler = BlockedHandler()
        let router = Router()
        router.onSlashCommand("/echo") { context, _ in
            try await context.ack()
            await handler.work()
        }

        try await expectEarlyResponse(from: router, to: SignedRequest.slashCommand(), handler: handler)
    }

    @Test func `a view submission is answered with validation errors while its handler runs`() async throws {
        let handler = BlockedHandler()
        let router = Router()
        router.onViewSubmission("form") { context, _ in
            try await context.ack(errors: ["title": "Required"])
            await handler.work()
        }

        let body = try await expectEarlyResponse(from: router, to: SignedRequest.viewSubmission(), handler: handler)

        let data = try #require(body)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["response_action"] as? String == "errors")
        #expect(json["errors"] as? [String: String] == ["title": "Required"])
    }

    #if HummingbirdHTTPAdapter
    @Test func `Hummingbird sends the response while the handler runs`() async throws {
        let handler = BlockedHandler()
        let router = Router()
        router.onSlashCommand("/echo") { context, _ in
            try await context.ack()
            await handler.work()
        }
        let (ports, continuation) = AsyncStream<Int?>.makeStream()
        var adapter = HummingbirdAdapter(hostname: "127.0.0.1", port: 0)
        adapter.onServerRunning = { continuation.yield($0) }
        let app = SlackApp(
            slack: Slack(transport: MockTransport(), configuration: .init(signingSecret: "secret")),
            router: router,
            mode: .http(adapter),
        )
        let running = Task {
            defer { continuation.finish() }
            try await app.run()
        }
        defer { running.cancel() }

        let port = try #require(await ports.first { _ in true } ?? nil, "The server did not start")
        let url = try #require(URL(string: "http://127.0.0.1:\(port)"))
        let (head, body) = SignedRequest.slashCommand()
        var request = URLRequest(url: url.appending(path: "slack/events"))
        request.httpMethod = "POST"
        request.httpBody = body
        for field in head.headerFields {
            request.setValue(field.value, forHTTPHeaderField: field.name.rawName)
        }
        let (_, response) = try await URLSession.shared.data(for: request)

        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        await handler.release.open()
        #expect(await handler.finished.opens())
        running.cancel()
        _ = await running.result
    }
    #endif
}

/// Runs an app that receives `request`. Expects a 200 before the handler is released, and the handler to finish before the
/// app returns.
@discardableResult
private func expectEarlyResponse(
    from router: Router,
    to request: (HTTPRequest, Data),
    handler: BlockedHandler,
) async throws -> Data? {
    let (bodies, continuation) = AsyncStream<Data?>.makeStream()
    try await run(router) { handle in
        let (response, body) = try await handle(request.0, request.1)
        #expect(response.status == .ok)
        continuation.yield(body)
        await handler.release.open()
    }
    #expect(await handler.finished.isOpen)
    return await bodies.first { _ in true } ?? nil
}

/// A handler whose work ends only when the test releases it.
private struct BlockedHandler {
    let release = Gate()
    let finished = Gate()

    func work() async {
        #expect(await release.opens(), "The response waited for the handler")
        await finished.open()
    }
}
