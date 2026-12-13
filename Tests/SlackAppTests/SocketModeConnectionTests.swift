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
        try await withThrowingDiscardingTaskGroup { group in
            var slots = SocketModeHandlerSlots(limit: 2)
            for _ in 0 ..< 100 {
                try await slots.submit(to: &group) { await count.run() }
            }
        }
        #expect(await count.peak <= 2)
        #expect(await count.completed == 100)
    }

    @Test
    func `Socket Mode accepts frames larger than the websocket default`() throws {
        let payload = String(repeating: "x", count: 64000)
        let channel = EmbeddedChannel()
        defer { _ = try? channel.finish() }
        try channel.pipeline.syncOperations.addHandler(ByteToMessageHandler(
            WebSocketFrameDecoder(maxFrameSize: SlackApp.socketModeConfiguration.maxFrameSize),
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
        } catch let Slack.Error.genericError(message) {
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
        } catch let Slack.Error.genericError(message) {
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
