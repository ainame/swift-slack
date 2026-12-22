#if SocketMode
import Foundation
import HTTPTypes
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOWebSocket
import OpenAPIRuntime
import ServiceLifecycleTestKit
import SlackApp
import SlackClient
import Testing

/// Runs `SlackApp` against a local WebSocket server, to cover what happens between connections.
struct SocketModeLifecycleTests {
    @Test(.timeLimit(.minutes(1)))
    func `a running handler does not delay the next connection and is not cancelled`() async throws {
        let (gate, release) = AsyncStream<Void>.makeStream()
        let (outcomes, outcome) = AsyncStream<Bool>.makeStream()
        let router = Router()
        router.onSlashCommand("/slow") { context, _ in
            for await _ in gate {}
            outcome.yield(Task.isCancelled)
            // The connection has ended, so this throws. The app logs the error and keeps running.
            defer { outcome.yield(Task.isCancelled) }
            try await context.ack()
            Issue.record("Acknowledged on a closed connection")
        }

        try await withSocketModeServer(closingFirstConnectionAfter: Self.slashCommand) { server in
            let app = server.makeApp(router: router)
            try await withThrowingTaskGroup { group in
                group.addTask { try await app.run() }
                var connections = server.connections.makeAsyncIterator()
                #expect(await connections.next() == 1)
                // The handler of the first connection still waits for the gate here.
                #expect(await connections.next() == 2)
                release.finish()
                var results = outcomes.makeAsyncIterator()
                #expect(await results.next() == false)
                #expect(await results.next() == false)
                group.cancelAll()
                while await group.nextResult() != nil {}
            }
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func `graceful shutdown closes the connection without opening another`() async throws {
        try await withSocketModeServer { server in
            let app = server.makeApp(router: Router())
            try await testGracefulShutdown { trigger in
                try await withThrowingTaskGroup { group in
                    group.addTask { try await app.run() }
                    var connections = server.connections.makeAsyncIterator()
                    #expect(await connections.next() == 1)
                    trigger.triggerGracefulShutdown()
                    try await group.waitForAll()
                }
            }
            #expect(await server.transport.opened == 1)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func `a handler error stops the app when app errors are not recovered`() async throws {
        struct Failure: Error {}
        let router = Router()
        router.onSlashCommand("/slow") { _, _ in throw Failure() }

        try await withSocketModeServer(closingFirstConnectionAfter: Self.slashCommand) { server in
            await #expect(throws: Failure.self) {
                try await server.makeApp(router: router, options: [.autoReconnectWhenDisconnected]).run()
            }
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func `the app returns after its handlers finish when it does not reconnect`() async throws {
        let (outcomes, outcome) = AsyncStream<Bool>.makeStream()
        let router = Router()
        router.onSlashCommand("/slow") { _, _ in
            try await Task.sleep(for: .milliseconds(100))
            outcome.yield(true)
        }

        try await withSocketModeServer(closingFirstConnectionAfter: Self.slashCommand) { server in
            try await server.makeApp(router: router, options: [.recoverFromAppError]).run()
            outcome.finish()
            #expect(await outcomes.reduce(0) { count, _ in count + 1 } == 1)
            #expect(await server.transport.opened == 1)
        }
    }

    private static let slashCommand = """
    {"type":"slash_commands","envelope_id":"E1","accepts_response_payload":true,"payload":{\
    "token":"t","team_id":"T1","team_domain":"d","channel_id":"C1","channel_name":"c","user_id":"U1",\
    "user_name":"u","command":"/slow","text":"","api_app_id":"A1","is_enterprise_install":"false",\
    "response_url":"https://hooks.slack.com/commands/1","trigger_id":"1"}}
    """
}

private struct SocketModeServer {
    /// The number of each connection, yielded when its WebSocket upgrade completes.
    let connections: AsyncStream<Int>
    let transport: OpenConnectionTransport

    func makeApp(
        router: Router,
        options: SocketModeOptions = [.autoReconnectWhenDisconnected, .recoverFromAppError],
    ) -> SlackApp {
        SlackApp(
            slack: Slack(transport: transport, configuration: .init(appToken: "xapp-test")),
            router: router,
            mode: .socketMode(options: options),
        )
    }
}

/// Starts a WebSocket server on a local port for `body`. The server sends `frame` on the first connection and then
/// closes it, as Slack does when it refreshes a connection. Later connections stay open.
private func withSocketModeServer(
    closingFirstConnectionAfter frame: String? = nil,
    _ body: (SocketModeServer) async throws -> Void,
) async throws {
    let (connections, connected) = AsyncStream<Int>.makeStream()
    let upgrader = NIOWebSocketServerUpgrader(
        shouldUpgrade: { channel, _ in channel.eventLoop.makeSucceededFuture([:]) },
        upgradePipelineHandler: { channel, head in
            channel.eventLoop.makeCompletedFuture {
                // OpenConnectionTransport puts the number of the connection in the path.
                let number = Int(head.uri.dropFirst()) ?? 0
                try channel.pipeline.syncOperations.addHandler(SocketModeServerHandler(
                    frame: number == 1 ? frame : nil,
                ))
                connected.yield(number)
            }
        },
    )
    let listener = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
        .childChannelInitializer { channel in
            channel.pipeline.configureHTTPServerPipeline(withServerUpgrade: (upgraders: [upgrader], completionHandler: { _ in }))
        }
        .bind(host: "127.0.0.1", port: 0)
        .get()
    let port = try #require(listener.localAddress?.port)
    do {
        try await body(SocketModeServer(connections: connections, transport: OpenConnectionTransport(port: port)))
    } catch {
        try? await listener.close()
        throw error
    }
    try await listener.close()
}

private final class SocketModeServerHandler: ChannelInboundHandler {
    typealias InboundIn = WebSocketFrame
    typealias OutboundOut = WebSocketFrame

    private let frame: String?

    init(frame: String?) {
        self.frame = frame
    }

    func handlerAdded(context: ChannelHandlerContext) {
        guard let frame else { return }
        context.write(wrapOutboundOut(.init(fin: true, opcode: .text, data: ByteBuffer(string: frame))), promise: nil)
        context.writeAndFlush(wrapOutboundOut(.init(fin: true, opcode: .connectionClose, data: ByteBuffer())), promise: nil)
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        guard unwrapInboundIn(data).opcode == .connectionClose else { return }
        // The first connection already sent its close frame. A second one is ignored by the client.
        context.writeAndFlush(wrapOutboundOut(.init(fin: true, opcode: .connectionClose, data: ByteBuffer())), promise: nil)
        context.close(promise: nil)
    }
}

/// Answers `apps.connections.open` with a new URL on the local server each time.
private actor OpenConnectionTransport: ClientTransport {
    let port: Int
    private(set) var opened = 0

    init(port: Int) {
        self.port = port
    }

    func send(
        _: HTTPRequest,
        body _: HTTPBody?,
        baseURL _: URL,
        operationID: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        #expect(operationID == "appsConnectionsOpen")
        opened += 1
        var response = HTTPResponse(status: .ok)
        response.headerFields[.contentType] = "application/json"
        return (response, HTTPBody(#"{"ok":true,"url":"ws://127.0.0.1:\#(port)/\#(opened)"}"#))
    }
}
#endif
