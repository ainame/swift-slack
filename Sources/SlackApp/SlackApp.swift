import Foundation
import Logging
import OpenAPIAsyncHTTPClient
import OpenAPIRuntime
import ServiceLifecycle
import SlackClient
#if SocketMode
import NIOCore
import NIOFoundationCompat
import NIOPosix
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
        case http(any HTTPServerAdapter)
    }

    public struct EventContext: Sendable {
        public let client: APIProtocol
        public let logger: Logger
        public let respond: Respond
        public let say: Say
        /// How many times Slack has retried delivering this event, or `nil` for the first delivery.
        /// Slack retries when the app did not acknowledge the event in time; check this to skip duplicate work.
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
        case let .http(adapter):
            try await runHTTP(with: adapter)
        }
    }
}

#if SocketMode
extension SlackApp {
    private func runSocketMode(options: SocketModeOptions, pingInterval: Duration, appLogger: Logger?) async throws {
        precondition(pingInterval > .zero, "pingInterval must be greater than zero")
        let slack = slack
        let router = router
        let slots = SocketModeHandlerSlots(limit: 64, queueLimit: 64)
        // Without pings, a connection that a network change cut off without closing would look idle forever.
        var configuration = Self.socketModeConfiguration
        configuration.autoPing = .enabled(timePeriod: pingInterval)
        let (workers, continuation) = AsyncStream<SocketModeHandlerSlots.Handler>.makeStream()

        // Handlers run in this group rather than in one per connection, so that a handler still running when a
        // connection ends neither delays the next connection nor is cancelled with the old one.
        try await withThrowingDiscardingTaskGroup { [configuration] group in
            group.addTask {
                defer { continuation.finish() }
                try await Self.runSocketModeConnections(
                    slack: slack,
                    router: router,
                    slots: slots,
                    startWorker: { continuation.yield($0) },
                    configuration: configuration,
                    options: options,
                    appLogger: appLogger,
                )
            }
            for await worker in workers {
                group.addTask(operation: worker)
            }
        }
    }

    /// Runs one connection after another until the app stops.
    private static func runSocketModeConnections(
        slack: Slack,
        router: Router.FixedRouter,
        slots: SocketModeHandlerSlots,
        startWorker: @escaping @Sendable (@escaping SocketModeHandlerSlots.Handler) -> Void,
        configuration: WebSocketClientConfiguration,
        options: SocketModeOptions,
        appLogger: Logger?,
    ) async throws {
        let logger = await slack.logger
        let reconnection = SocketModeReconnection()

        // A graceful shutdown closes the connection. Opening another would only close it again.
        while !Task.isCancelled, !Task.isShuttingDownGracefully {
            do {
                let url = try await slack.openSocketModeConnection()
                try await runSocketModeConnection(
                    with: url,
                    slack: slack,
                    router: router,
                    slots: slots,
                    startWorker: startWorker,
                    onConnect: { await reconnection.connected() },
                    configuration: configuration,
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

    private static func runSocketModeConnection(
        with url: String,
        slack: Slack,
        router: Router.FixedRouter,
        slots: SocketModeHandlerSlots,
        startWorker: @escaping @Sendable (@escaping SocketModeHandlerSlots.Handler) -> Void,
        onConnect: @escaping @Sendable () async -> Void,
        configuration: WebSocketClientConfiguration,
        options: SocketModeOptions,
        appLogger: Logger?,
    ) async throws {
        let client = await slack.client
        let transport = await slack.transport
        let logger = await slack.logger
        let runtimeLogger = appLogger ?? logger

        let ws = WebSocketClient(url: url, configuration: configuration, logger: logger) { inbound, outbound, context in
            context.logger.info("SocketMode client connected")
            await onConnect()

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

                    let accepted = try await slots.submit(startWorker: startWorker, acknowledge: autoAck) {
                        do {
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

    static var socketModeConfiguration: WebSocketClientConfiguration {
        .init(maxFrameSize: socketModeMessageLimit)
    }
}
#endif

extension SlackApp {
    private func runHTTP(with adapter: any HTTPServerAdapter) async throws {
        let handler = AppHTTPHandler(slack: slack, router: router)
        try await adapter.run(handler: handler.handle)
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
