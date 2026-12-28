import Foundation
import HTTPTypes
@testable import SlackApp
import SlackClient
import Testing

/// Checks that Slack gets its response only after the handler has ended when `processBeforeResponse` is set.
struct HTTPProcessBeforeResponseTests {
    struct Failure: Error {}

    #if Events
    @Test func `an event is answered after its handler finishes`() async throws {
        let finished = Gate()
        let router = Router()
        router.onEvent(MessageEvent.self) { _, _, _ in
            // Time for a response that does not wait to arrive.
            try await Task.sleep(for: .milliseconds(50))
            await finished.open()
        }

        let response = try await response(to: SignedRequest.messageEvent(), from: router) {
            #expect(await finished.isOpen)
        }
        #expect(response.status == .ok)
    }

    @Test func `an event whose handler throws gets a 500, so that Slack delivers it again`() async throws {
        let router = Router()
        router.onEvent(MessageEvent.self) { _, _, _ in throw Failure() }

        #expect(try await response(to: SignedRequest.messageEvent(), from: router).status == .internalServerError)
    }

    @Test func `an event that no handler matches gets a 200`() async throws {
        #expect(try await response(to: SignedRequest.messageEvent(), from: Router()).status == .ok)
    }
    #endif

    @Test func `an acknowledgement is sent after the handler finishes`() async throws {
        let finished = Gate()
        let router = Router()
        router.onViewSubmission("form") { context, _ in
            try await context.ack(errors: ["title": "Required"])
            // Time for a response that does not wait to arrive.
            try await Task.sleep(for: .milliseconds(50))
            await finished.open()
        }

        let response = try await response(to: SignedRequest.viewSubmission(), from: router) {
            #expect(await finished.isOpen)
        }
        #expect(response.status == .ok)
        let body = try #require(response.body)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["errors"] as? [String: String] == ["title": "Required"])
    }

    @Test func `a handler that throws after acknowledging gets a 500`() async throws {
        let router = Router()
        router.onSlashCommand("/echo") { context, _ in
            try await context.ack()
            throw Failure()
        }

        #expect(try await response(to: SignedRequest.slashCommand(), from: router).status == .internalServerError)
    }

    @Test func `a handler that throws gets a 500 even if onError acknowledges`() async throws {
        let router = Router()
        router.onSlashCommand("/echo") { _, _ in throw Failure() }
        router.onError { context, _, _ in
            guard case let .request(context) = context else { return }
            try await context.ack()
        }

        #expect(try await response(to: SignedRequest.slashCommand(), from: router).status == .internalServerError)
    }

    @Test func `a handler that never acknowledges gets a 500`() async throws {
        let router = Router()
        router.onSlashCommand("/echo") { _, _ in }

        #expect(try await response(to: SignedRequest.slashCommand(), from: router).status == .internalServerError)
    }

    @Test func `a command that no handler matches gets an empty 200`() async throws {
        let response = try await response(to: SignedRequest.slashCommand(), from: Router())
        #expect(response.status == .ok)
        #expect(response.body == nil)
    }

    @Test func `an acknowledgement from onUnmatched is sent`() async throws {
        let router = Router()
        router.onUnmatched { context, _ in
            guard case let .request(context) = context else { return }
            try await context.ack(errors: ["title": "Required"])
        }

        let response = try await response(to: SignedRequest.viewSubmission(), from: router)
        #expect(response.status == .ok)
        #expect(response.body != nil)
    }

    @Test func `a second acknowledgement throws, and the first is sent`() async throws {
        let router = Router()
        router.onViewSubmission("form") { context, _ in
            try await context.ack(errors: ["title": "Required"])
            await #expect(throws: Slack.Error.self) { try await context.ack() }
        }

        let response = try await response(to: SignedRequest.viewSubmission(), from: router)
        #expect(response.status == .ok)
        #expect(response.body != nil)
    }

    /// Runs an app with `processBeforeResponse` for one request, and calls `onResponse` as soon as there is a response.
    private func response(
        to request: (HTTPRequest, Data),
        from router: Router,
        onResponse: @escaping @Sendable () async -> Void = {},
    ) async throws -> (status: HTTPResponse.Status, body: Data?) {
        let (responses, continuation) = AsyncStream<(status: HTTPResponse.Status, body: Data?)>.makeStream()
        try await run(router, configuration: .init(processBeforeResponse: true)) { handle in
            let (response, body) = try await handle(request.0, request.1)
            await onResponse()
            continuation.yield((response.status, body))
        }
        return try #require(await responses.first { _ in true })
    }
}
