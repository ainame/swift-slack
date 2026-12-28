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

        try await withSocketModeServer(firstConnection: .closesAfterCommand) { server in
            let app = server.makeApp(router: router)
            async let _ = app.run()
            var connections = server.connections.makeAsyncIterator()
            #expect(await connections.next() == 1)
            // The handler of the first connection still waits for the gate here.
            #expect(await connections.next() == 2)
            release.finish()
            var results = outcomes.makeAsyncIterator()
            #expect(await results.next() == false)
            #expect(await results.next() == false)
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [1, 2])
    func `the app runs no more handlers at a time than its limit`(maxConcurrentHandlers: Int) async throws {
        let (gate, release) = AsyncStream<Void>.makeStream()
        let (handled, handler) = AsyncStream<Void>.makeStream()
        let router = Router()
        router.onSlashCommand("/slow") { _, _ in
            for await _ in gate {}
            handler.yield()
        }

        try await withSocketModeServer(
            firstConnection: .closesAfterCommand,
            messages: [slashCommand, slashCommand],
        ) { server in
            let app = server.makeApp(router: router, configuration: .init(maxConcurrentHandlers: maxConcurrentHandlers))
            try await testGracefulShutdown { trigger in
                try await withThrowingTaskGroup { group in
                    group.addTask { try await app.run() }
                    var connections = server.connections.makeAsyncIterator()
                    #expect(await connections.next() == 1)
                    // The app has read both commands once it opens the next connection.
                    #expect(await connections.next() == 2)
                    release.finish()
                    trigger.triggerGracefulShutdown()
                    try await group.waitForAll()
                }
            }
        }
        handler.finish()
        #expect(await handled.reduce(0) { count, _ in count + 1 } == maxConcurrentHandlers)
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

        try await withSocketModeServer(firstConnection: .closesAfterCommand) { server in
            await #expect(throws: Failure.self) {
                try await server.makeApp(router: router, configuration: .init(recoverFromAppError: false)).run()
            }
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func `the app returns after its handlers finish when it does not reconnect`() async throws {
        try await withSocketModeServer(firstConnection: .closesAfterCommand) { server in
            try await confirmation { finished in
                let router = Router()
                router.onSlashCommand("/slow") { _, _ in
                    try await Task.sleep(for: .milliseconds(100))
                    finished()
                }
                try await server.makeApp(router: router, configuration: .init(autoReconnectWhenDisconnected: false)).run()
            }
            #expect(await server.transport.opened == 1)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func `a connection reset after connecting opens another connection`() async throws {
        try await withSocketModeServer(firstConnection: .resetsAfterAcknowledgement) { server in
            async let _ = server.makeApp(router: Self.acknowledgingRouter()).run()
            var connections = server.connections.makeAsyncIterator()
            #expect(await connections.next() == 1)
            #expect(await connections.next() == 2)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func `a connection reset stops the app when it does not reconnect`() async throws {
        try await withSocketModeServer(firstConnection: .resetsAfterAcknowledgement) { server in
            await #expect(throws: IOError.self) {
                try await server.makeApp(router: Self.acknowledgingRouter(), configuration: .init(autoReconnectWhenDisconnected: false)).run()
            }
            #expect(await server.transport.opened == 1)
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [
        OpenConnectionTransport.Failure.unreachable,
        .status(503, body: ""),
        .status(429, body: ""),
        .status(200, body: #"{"ok":false,"error":"internal_error"}"#),
    ])
    func `a temporary failure to open the next connection is retried`(failure: OpenConnectionTransport.Failure) async throws {
        try await withSocketModeServer(firstConnection: .closesAfterCommand, failures: [2: failure]) { server in
            async let _ = server.makeApp(router: Self.acknowledgingRouter()).run()
            var connections = server.connections.makeAsyncIterator()
            #expect(await connections.next() == 1)
            #expect(await connections.next() == 3)
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [
        OpenConnectionTransport.Failure.status(200, body: #"{"ok":false,"error":"invalid_auth"}"#),
        .status(403, body: ""),
    ])
    func `a permanent failure to open the next connection stops the app`(failure: OpenConnectionTransport.Failure) async throws {
        try await withSocketModeServer(firstConnection: .closesAfterCommand, failures: [2: failure]) { server in
            await #expect(throws: (any Error).self) {
                try await server.makeApp(router: Self.acknowledgingRouter()).run()
            }
            #expect(await server.transport.opened == 2)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func `a failure to open the first connection stops the app with the original error`() async throws {
        let failure = OpenConnectionTransport.Failure.status(200, body: #"{"ok":false,"error":"internal_error"}"#)
        try await withSocketModeServer(failures: [1: failure]) { server in
            await #expect(throws: Slack.Error.self) { try await server.makeApp(router: Router()).run() }
            #expect(await server.transport.opened == 1)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func `graceful shutdown ends the wait before the next connection`() async throws {
        let failure = OpenConnectionTransport.Failure.status(429, body: "", retryAfter: 3600)
        try await withSocketModeServer(firstConnection: .closesAfterCommand, failures: [2: failure]) { server in
            try await testGracefulShutdown { trigger in
                try await withThrowingTaskGroup { group in
                    group.addTask { try await server.makeApp(router: Self.acknowledgingRouter()).run() }
                    while await server.transport.opened < 2 {
                        try await Task.sleep(for: .milliseconds(10))
                    }
                    // Lets the app get from the failed call into the wait.
                    try await Task.sleep(for: .milliseconds(200))
                    trigger.triggerGracefulShutdown()
                    try await group.waitForAll()
                }
            }
            #expect(await server.transport.opened == 2)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func `a connection that stops answering pings is replaced`() async throws {
        try await withSocketModeServer(firstConnection: .ignoresPings) { server in
            let app = server.makeApp(router: Router(), configuration: .init(pingInterval: .milliseconds(500)))
            async let _ = app.run()
            var connections = server.connections.makeAsyncIterator()
            #expect(await connections.next() == 1)
            #expect(await connections.next() == 2)
            // The second connection answers, so it stays open for longer than two pings.
            try? await Task.sleep(for: .milliseconds(1500))
            #expect(await server.transport.opened == 2)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func `the app returns when a connection stops answering pings and it does not reconnect`() async throws {
        try await withSocketModeServer(firstConnection: .ignoresPings) { server in
            let app = server.makeApp(
                router: Router(),
                configuration: .init(autoReconnectWhenDisconnected: false, pingInterval: .milliseconds(200)),
            )
            let elapsed = try await ContinuousClock().measure { try await app.run() }
            // The default interval would take at least 10 seconds.
            #expect(elapsed < .seconds(10))
            #expect(await server.transport.opened == 1)
        }
    }

    #if Events && WebAPI_Functions
    @Test(.timeLimit(.minutes(1)), arguments: [stepEvent, stepButtonClick])
    func `a custom step finishes from its event or its button with its own token`(message: String) async throws {
        let router = Router()
        router.onFunction(TicketStep.self) { _, inputs in .complete(.init(id: inputs.title)) }
        router.onAction("finish") { context, _ in
            try await context.ack()
            try await context.function(TicketStep.self).complete(.init(id: "hey"))
        }

        try await withSocketModeServer(firstConnection: .closesAfterAcknowledgement, messages: [message]) { server in
            try await server.makeApp(router: router, configuration: .init(autoReconnectWhenDisconnected: false)).run()
            #expect(await server.transport.stepAuthorizations == ["Bearer xwfp-step"])
        }
    }
    #endif

    private static func acknowledgingRouter() -> Router {
        let router = Router()
        router.onSlashCommand("/slow") { context, _ in try await context.ack() }
        return router
    }
}

private let slashCommand = """
{"type":"slash_commands","envelope_id":"E1","accepts_response_payload":true,"payload":{\
"token":"t","team_id":"T1","team_domain":"d","channel_id":"C1","channel_name":"c","user_id":"U1",\
"user_name":"u","command":"/slow","text":"","api_app_id":"A1","is_enterprise_install":"false",\
"response_url":"https://hooks.slack.com/commands/1","trigger_id":"1"}}
"""

#if Events && WebAPI_Functions
private enum TicketStep: SlackFunction {
    static let callbackId = "create_ticket"
    struct Inputs: Decodable { let title: String }
    struct Outputs: Encodable { let id: String }
}

private let stepEvent = """
{"type":"events_api","envelope_id":"E1","accepts_response_payload":false,"payload":{\
"team_id":"T1","api_app_id":"A1","type":"event_callback","event_id":"Ev1","event_time":1,"event":{\
"type":"function_executed","function":{"id":"Fn1","callback_id":"create_ticket"},"inputs":{"title":"hey"},\
"function_execution_id":"Fx1","bot_access_token":"xwfp-step"}}}
"""

private let stepButtonClick = """
{"type":"interactive","envelope_id":"E1","accepts_response_payload":true,"payload":{\
"type":"block_actions","team":{"id":"T1","domain":"d"},"user":{"id":"U1"},"api_app_id":"A1",\
"container":{"type":"message","message_ts":"1.1","channel_id":"D1","is_ephemeral":false},\
"actions":[{"type":"button","block_id":"b","action_id":"finish","action_ts":"1.2"}],\
"function_data":{"execution_id":"Fx1","function":{"callback_id":"create_ticket"}},\
"interactivity":{"interactivity_pointer":"1.2.3"},"bot_access_token":"xwfp-step"}}
"""
#endif

private struct SocketModeServer {
    /// The number of each connection, yielded when its WebSocket upgrade completes.
    let connections: AsyncStream<Int>
    let transport: OpenConnectionTransport

    func makeApp(router: Router, configuration: SocketModeConfiguration = .init()) -> SlackApp {
        SlackApp(
            slack: Slack(transport: transport, configuration: .init(appToken: "xapp-test")),
            router: router,
            mode: .socketMode(configuration: configuration),
        )
    }
}

/// What the server does with the first connection. Later connections stay open and answer pings.
private enum FirstConnection {
    case staysOpen
    /// Sends the messages and closes, as Slack does when it refreshes a connection.
    case closesAfterCommand
    /// Sends the messages and closes once the app acknowledges one.
    case closesAfterAcknowledgement
    /// Sends the messages and drops the TCP connection once the app acknowledges one.
    case resetsAfterAcknowledgement
    case ignoresPings
}

/// Starts a WebSocket server on a local port for `body`. The first connection sends `messages`. `failures` replaces the response to the
/// `apps.connections.open` calls with those numbers.
private func withSocketModeServer(
    firstConnection: FirstConnection = .staysOpen,
    messages: [String] = [slashCommand],
    failures: [Int: OpenConnectionTransport.Failure] = [:],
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
                    behavior: number == 1 ? firstConnection : .staysOpen,
                    messages: messages,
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
        try await body(SocketModeServer(
            connections: connections,
            transport: OpenConnectionTransport(port: port, failures: failures),
        ))
    } catch {
        try? await listener.close()
        throw error
    }
    try await listener.close()
}

private final class SocketModeServerHandler: ChannelInboundHandler {
    typealias InboundIn = WebSocketFrame
    typealias OutboundOut = WebSocketFrame

    private let behavior: FirstConnection
    private let messages: [String]

    init(behavior: FirstConnection, messages: [String]) {
        self.behavior = behavior
        self.messages = messages
    }

    func handlerAdded(context: ChannelHandlerContext) {
        guard behavior != .staysOpen, behavior != .ignoresPings else { return }
        for message in messages {
            send(.text, ByteBuffer(string: message), context: context)
        }
        if behavior == .closesAfterCommand {
            send(.connectionClose, ByteBuffer(), context: context)
        }
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let frame = unwrapInboundIn(data)
        switch frame.opcode {
        case .ping where behavior != .ignoresPings:
            send(.pong, frame.unmaskedData, context: context)
        case .text where behavior == .closesAfterAcknowledgement:
            send(.connectionClose, ByteBuffer(), context: context)
        case .text where behavior == .resetsAfterAcknowledgement:
            // Closing with a zero linger time sends a TCP reset instead of a normal close.
            let channel = context.channel
            (channel as? any SocketOptionProvider)?.setSoLinger(linger(l_onoff: 1, l_linger: 0)).whenComplete { _ in
                channel.close(promise: nil)
            }
        case .connectionClose:
            // The first connection already sent its close frame. A second one is ignored by the client.
            send(.connectionClose, ByteBuffer(), context: context)
            context.close(promise: nil)
        default:
            break
        }
    }

    private func send(_ opcode: WebSocketOpcode, _ data: ByteBuffer, context: ChannelHandlerContext) {
        context.writeAndFlush(wrapOutboundOut(.init(fin: true, opcode: opcode, data: data)), promise: nil)
    }
}

/// Answers `apps.connections.open` with a new URL on the local server each time, except for the calls in `failures`.
/// Accepts `functions.completeSuccess` and records its token.
actor OpenConnectionTransport: ClientTransport {
    enum Failure: Error {
        case unreachable
        case status(Int, body: String, retryAfter: Int? = nil)
    }

    let port: Int
    let failures: [Int: Failure]
    private(set) var opened = 0
    private(set) var stepAuthorizations: [String?] = []

    init(port: Int, failures: [Int: Failure] = [:]) {
        self.port = port
        self.failures = failures
    }

    func send(
        _ request: HTTPRequest,
        body _: HTTPBody?,
        baseURL _: URL,
        operationID: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        if operationID == "functionsCompleteSuccess" {
            stepAuthorizations.append(request.headerFields[.authorization])
            return (HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]), HTTPBody(#"{"ok":true}"#))
        }
        #expect(operationID == "appsConnectionsOpen")
        opened += 1
        switch failures[opened] {
        case .unreachable:
            throw Failure.unreachable
        case let .status(code, body, retryAfter):
            var response = HTTPResponse(status: .init(code: code))
            response.headerFields[.contentType] = "application/json"
            response.headerFields[.retryAfter] = retryAfter.map(String.init)
            return (response, HTTPBody(body))
        case nil:
            var response = HTTPResponse(status: .ok)
            response.headerFields[.contentType] = "application/json"
            return (response, HTTPBody(#"{"ok":true,"url":"ws://127.0.0.1:\#(port)/\#(opened)"}"#))
        }
    }
}
#endif
