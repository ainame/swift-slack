#if SocketMode
import Foundation
import HTTPTypes
import NIOCore
import NIOEmbedded
import NIOWebSocket
import OpenAPIRuntime
@testable import SlackApp
import SlackClient
import Testing

struct SocketModeConnectionTests {
    @Test
    func `slots limit concurrent handlers and return after completion`() async throws {
        actor Count {
            var running = 0
            var peak = 0
            var completed = 0

            func run() async {
                running += 1
                peak = max(peak, running)
                await Task.yield()
                running -= 1
                completed += 1
            }
        }

        let count = Count()
        try await withSocketModeHandlerSlots(limit: 2, queueLimit: 100) { slots in
            for _ in 0 ..< 100 {
                let accepted = try await slots.submit(acknowledge: {}) { await count.run() }
                #expect(accepted)
            }
        }
        #expect(await count.peak <= 2)
        #expect(await count.completed == 100)
    }

    @Test(.timeLimit(.minutes(1)))
    func `a busy connection acknowledges queued events and rejects overflow without blocking the reader`() async throws {
        actor Trace {
            var entries: [String] = []
            func record(_ entry: String) {
                entries.append(entry)
            }
        }

        let trace = Trace()
        let (gate, release) = AsyncStream<Void>.makeStream()
        try await withSocketModeHandlerSlots(limit: 1, queueLimit: 2) { slots in
            defer { release.finish() }
            let started = try await slots.submit {
                for await _ in gate {}
            }
            #expect(started)
            let interactive = try await slots.submit { Issue.record("Unexpected interaction") }
            #expect(!interactive)
            for id in 1 ... 3 {
                let accepted = try await slots.submit(acknowledge: {
                    await trace.record("ack \(id)")
                }) {
                    await trace.record("dispatch \(id)")
                }
                #expect(accepted == (id <= 2))
            }
            #expect(await trace.entries == ["ack 1", "ack 2"])
        }
        #expect(await trace.entries == ["ack 1", "ack 2", "dispatch 1", "dispatch 2"])
    }

    @Test(.timeLimit(.minutes(1)))
    func `a handler that cancels its own task leaves queued events running`() async throws {
        let (gate, release) = AsyncStream<Void>.makeStream()
        let (dispatched, continuation) = AsyncStream<Int>.makeStream()
        try await withSocketModeHandlerSlots(limit: 1, queueLimit: 2) { slots in
            _ = try await slots.submit {
                for await _ in gate {}
                withUnsafeCurrentTask { $0?.cancel() }
            }
            for id in 1 ... 2 {
                let accepted = try await slots.submit(acknowledge: {}) {
                    #expect(!Task.isCancelled)
                    continuation.yield(id)
                }
                #expect(accepted)
            }
            release.finish()
        }
        continuation.finish()
        #expect(await dispatched.reduce(into: []) { $0.append($1) } == [1, 2])
    }

    @Test
    func `the default configuration keeps its values`() {
        let configuration = SocketModeConfiguration()
        #expect(configuration.autoReconnectWhenDisconnected)
        #expect(configuration.recoverFromAppError)
        #expect(configuration.pingInterval == .seconds(10))
        #expect(configuration.maxConcurrentHandlers == 64)
    }

    @Test
    func `the largest limit accepts events`() async throws {
        try await withSocketModeHandlerSlots(limit: .max, queueLimit: 64) { slots in
            let accepted = try await slots.submit(acknowledge: {}) {}
            #expect(accepted)
        }
    }

    @Test
    func `a failed automatic acknowledgement frees its reservation without dispatching`() async throws {
        struct Failure: Error {}
        try await withSocketModeHandlerSlots(limit: 1, queueLimit: 0) { slots in
            do {
                _ = try await slots.submit(acknowledge: { throw Failure() }) {
                    Issue.record("Dispatched after a failed ACK")
                }
                Issue.record("Missing ACK failure")
            } catch is Failure {}
            let accepted = try await slots.submit {}
            #expect(accepted)
        }
    }

    @Test
    func `Socket Mode accepts frames larger than the websocket default`() throws {
        let payload = String(repeating: "x", count: 64000)
        let channel = EmbeddedChannel()
        defer { _ = try? channel.finish() }
        try channel.pipeline.syncOperations.addHandler(ByteToMessageHandler(
            WebSocketFrameDecoder(maxFrameSize: SlackApp.webSocketConfiguration(pingInterval: .seconds(10)).maxFrameSize),
        ))
        // An unmasked text frame sent by the server, with a 16-bit extended length.
        var bytes = channel.allocator.buffer(capacity: payload.utf8.count + 4)
        bytes.writeInteger(UInt8(0x81))
        bytes.writeInteger(UInt8(126))
        bytes.writeInteger(UInt16(payload.utf8.count))
        bytes.writeString(payload)
        try channel.writeInbound(bytes)
        let frame = try #require(try channel.readInbound(as: WebSocketFrame.self))
        #expect(frame.opcode == .text)
        #expect(frame.data.getString(at: frame.data.readerIndex, length: frame.data.readableBytes) == payload)
    }

    @Test(arguments: ["invalid_auth", "missing_scope", "not_allowed_token_type"])
    func `Slack failures preserve the API error and restore bot authentication`(code: String) async throws {
        let transport = ConnectionTransport(response: "{\"ok\":false,\"error\":\"\(code)\"}")
        let slack = Slack(transport: transport, configuration: .init(appToken: "xapp-test", token: "xoxb-test"))
        do {
            _ = try await slack.openSocketModeConnection()
            Issue.record("Accepted a failed connection")
        } catch {
            #expect(!error.isTemporary)
            guard case let Slack.Error.genericError(message) = error.underlying else { throw error }
            #expect(message == "apps.connections.open failed: \(code)")
        }
        _ = try await slack.client.authTest()
        #expect(await transport.authorization == ["Bearer xapp-test", "Bearer xoxb-test"])
    }

    @Test
    func `transport failures restore bot authentication`() async throws {
        let transport = ConnectionTransport(response: nil)
        let slack = Slack(transport: transport, configuration: .init(appToken: "xapp-test", token: "xoxb-test"))
        await #expect(throws: (any Error).self) { try await slack.openSocketModeConnection() }
        _ = try await slack.client.authTest()
        #expect(await transport.authorization == ["Bearer xapp-test", "Bearer xoxb-test"])
    }

    @Test
    func `successful connections return the URL and restore bot authentication`() async throws {
        let transport = ConnectionTransport(response: #"{"ok":true,"url":"wss://example.invalid/socket"}"#)
        let slack = Slack(transport: transport, configuration: .init(appToken: "xapp-test", token: "xoxb-test"))
        #expect(try await slack.openSocketModeConnection() == "wss://example.invalid/socket")
        _ = try await slack.client.authTest()
        #expect(await transport.authorization == ["Bearer xapp-test", "Bearer xoxb-test"])
    }

    @Test(arguments: [#"{"ok":true}"#, #"{"ok":true,"url":""}"#])
    func `successful responses still require a connection URL`(body: String) async throws {
        let transport = ConnectionTransport(response: body)
        let slack = Slack(transport: transport, configuration: .init(appToken: "xapp-test", token: "xoxb-test"))
        do {
            _ = try await slack.openSocketModeConnection()
            Issue.record("Accepted a missing connection URL")
        } catch {
            guard case let Slack.Error.genericError(message) = error.underlying else { throw error }
            #expect(message == "apps.connections.open succeeded but returned no connection URL")
        }
    }

    @Test(arguments: [true, false])
    func `opening a connection preserves rotated or absent bot credentials`(rotate: Bool) async throws {
        let transport = ConnectionTransport(response: #"{"ok":true,"url":"wss://example.invalid/socket"}"#)
        let slack = Slack(transport: transport, configuration: .init(appToken: "app", token: rotate ? "original" : nil))
        if rotate {
            await slack.setToken("rotated")
        }
        _ = try await slack.openSocketModeConnection()
        _ = try await slack.client.authTest()
        #expect(await transport.authorization == ["Bearer app", rotate ? "Bearer rotated" : ""])
    }

    @Test
    func `missing app tokens fail before calling Slack`() async {
        let transport = ConnectionTransport(response: nil)
        let slack = Slack(transport: transport, configuration: .init(token: "xoxb-test"))
        await #expect(throws: (any Error).self) { try await slack.openSocketModeConnection() }
        #expect(await transport.authorization.isEmpty)
    }
}

private actor ConnectionTransport: ClientTransport {
    struct Failure: Error {}
    let response: String?
    private(set) var authorization: [String] = []

    init(response: String?) {
        self.response = response
    }

    func send(
        _ request: HTTPRequest,
        body _: HTTPBody?,
        baseURL _: URL,
        operationID: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        authorization.append(request.headerFields[.authorization] ?? "")
        let body: String
        if operationID == "appsConnectionsOpen" {
            guard let response else { throw Failure() }
            body = response
        } else {
            #expect(operationID == "authTest")
            body = #"{"ok":true}"#
        }
        var response = HTTPResponse(status: .ok)
        response.headerFields[.contentType] = "application/json"
        return (response, HTTPBody(body))
    }
}
#endif
