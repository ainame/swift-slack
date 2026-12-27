import Dispatch
import Foundation
import HTTPTypes
@testable import SlackApp
import SlackBlockKit
import SlackClient
import Testing

/// Checks what happens to requests and handlers when either of them ends, or the app stops, before the other.
struct HTTPHandlerLifetimeTests {
    struct Failure: Error {}

    // MARK: Stopping the app

    @Test func `a handler that runs when the server stops still answers its request, and later requests are rejected`() async throws {
        let started = Gate(), stopped = Gate()
        let router = Router()
        router.onSlashCommand("/echo") { context, _ in
            await started.open()
            #expect(await stopped.opens())
            try await context.ack()
        }

        // The server stops once the handler has started, without waiting for its response.
        let (handles, continuation) = AsyncStream<HTTPServerHandler>.makeStream()
        async let app: Void = run(router) { handle in
            continuation.yield(handle)
            #expect(await started.opens())
        }
        let handle = try #require(await handles.first { _ in true })
        let task = deliverSeparately(SignedRequest.slashCommand(), to: handle)
        #expect(await started.opens())

        // The server may take a moment to stop. Until then, a view submission gets a 200, because no handler matches it.
        // Afterwards it gets a 503, although the slash command's handler is still running.
        let (request, body) = SignedRequest.viewSubmission()
        var status = HTTPResponse.Status.ok
        let deadline = ContinuousClock.now + .seconds(5)
        while status == .ok, ContinuousClock.now < deadline {
            status = try await handle(request, body).response.status
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(status == .serviceUnavailable)

        await stopped.open()
        #expect(try await task.value == .ok)
        try await app
    }

    #if Events
    @Test func `an event that arrives after the server stops is rejected, so that Slack delivers it again`() async throws {
        let router = Router()
        router.onEvent { _, _ in Issue.record("Handled an event after the server stopped") }
        let (handles, continuation) = AsyncStream<HTTPServerHandler>.makeStream()
        try await run(router) { continuation.yield($0) }
        let handle = try #require(await handles.first { _ in true })

        let (request, body) = SignedRequest.messageEvent()
        #expect(try await handle(request, body).response.status == .serviceUnavailable)
    }
    #endif

    @Test(arguments: [true, false])
    func `an unanswered request gets a 500 when the server fails or the app is cancelled`(serverFails: Bool) async throws {
        let started = Gate(), cancelled = Gate()
        let router = Router()
        router.onSlashCommand("/echo") { _, _ in
            await started.open()
            do {
                try await Task.sleep(for: .seconds(60))
            } catch {
                await cancelled.open()
                throw error
            }
        }

        let (tasks, continuation) = AsyncStream<Task<HTTPResponse.Status, any Error>>.makeStream()
        let fixedRouter = Router.FixedRouter(from: router)
        let app = Task {
            try await AppHTTPHandler(slack: makeSlack(), router: fixedRouter).run(with: ClosureAdapter { handle in
                continuation.yield(deliverSeparately(SignedRequest.slashCommand(), to: handle))
                #expect(await started.opens())
                if serverFails {
                    throw Failure()
                }
                try await Task.sleep(for: .seconds(60))
            })
        }
        let task = try #require(await tasks.first { _ in true })
        #expect(await started.opens())
        if !serverFails {
            app.cancel()
        }

        #expect(try await task.value == .internalServerError)
        #expect(await cancelled.isOpen)
        if serverFails {
            await #expect(throws: Failure.self) { try await app.value }
        } else {
            await #expect(throws: CancellationError.self) { try await app.value }
        }
    }

    @Test func `every accepted handler runs, even if the app is cancelled before it starts`() async throws {
        let (finished, continuation) = AsyncStream<Int>.makeStream()
        let (appTasks, appContinuation) = AsyncStream<Task<Void, any Error>>.makeStream()
        let handler = AppHTTPHandler(slack: makeSlack(), router: .init(from: Router()))
        // Tasks run one at a time here, so no handler can start before the closure below cancels the app.
        let app = Task(executorPreference: SerialTaskExecutor()) {
            try await handler.run(with: ClosureAdapter { _ in
                let appTask = await appTasks.first { _ in true }
                for id in 0 ..< 100 {
                    let accepted = handler.enqueue {
                        #expect(Task.isCancelled)
                        continuation.yield(id)
                    }
                    #expect(accepted)
                }
                appTask?.cancel()
                let accepted = handler.enqueue { Issue.record("Accepted a handler after cancellation") }
                #expect(!accepted)
            })
        }
        appContinuation.yield(app)
        try await app.value
        continuation.finish()

        #expect(await finished.reduce(into: Set()) { $0.insert($1) } == Set(0 ..< 100))
    }

    @Test func `every handler accepted while the server stops runs`() async throws {
        let (outcomes, continuation) = AsyncStream<Int>.makeStream()
        let (submitters, submitterContinuation) = AsyncStream<Task<Void, Never>>.makeStream()
        let handler = AppHTTPHandler(slack: makeSlack(), router: .init(from: Router()))
        try await handler.run(with: ClosureAdapter { _ in
            let firstAccepted = (0 ..< 4).map { _ in Gate() }
            for gate in firstAccepted {
                submitterContinuation.yield(Task {
                    // +1 for an accepted handler, -1 for one that ran: the sum is 0 if every accepted handler ran.
                    for _ in 0 ..< 10000 {
                        guard handler.enqueue({ continuation.yield(-1) }) else { break }
                        continuation.yield(1)
                        await gate.open()
                        await Task.yield()
                    }
                })
            }
            for gate in firstAccepted {
                #expect(await gate.opens())
            }
        })
        submitterContinuation.finish()
        for await submitter in submitters {
            await submitter.value
        }
        continuation.finish()

        #expect(await outcomes.reduce(0, +) == 0)
    }

    // MARK: Isolation

    #if Events
    @Test(arguments: [true, false])
    func `a handler that throws or cancels its own task leaves the others running`(cancels: Bool) async throws {
        let started = Gate(), ended = Gate(), finished = Gate()
        let router = Router()
        router.onEvent(MessageEvent.self) { _, _, _ in
            await started.open()
            #expect(await ended.opens())
            // Time for a wrongly shared cancellation to arrive.
            try await Task.sleep(for: .milliseconds(20))
            await finished.open()
        }
        router.onSlashCommand("/echo") { context, _ in
            #expect(await started.opens())
            if cancels {
                withUnsafeCurrentTask { $0?.cancel() }
            }
            await ended.open()
            try await context.ack()
            throw Failure()
        }

        try await run(router) { handle in
            for (request, body) in [SignedRequest.messageEvent(), SignedRequest.slashCommand(), SignedRequest.slashCommand()] {
                let status = try await handle(request, body).response.status
                #expect(status == .ok)
            }
        }
        #expect(await finished.isOpen)
    }
    #endif

    @Test func `a request that stops waiting leaves its handler running, and its first ack succeeds`() async throws {
        let started = Gate(), release = Gate(), finished = Gate()
        let router = Router()
        router.onSlashCommand("/echo") { context, _ in
            await started.open()
            #expect(await release.opens())
            try await context.ack()
            #expect(!Task.isCancelled)
            await finished.open()
        }

        try await run(router) { handle in
            let request = Task {
                let (request, body) = SignedRequest.slashCommand()
                _ = try await handle(request, body)
            }
            #expect(await started.opens())
            request.cancel()
            await #expect(throws: CancellationError.self) { try await request.value }
            await release.open()
        }
        #expect(await finished.isOpen)
    }

    // MARK: Acknowledging

    @Test func `only one of several acknowledgements succeeds`() async throws {
        let (results, continuation) = AsyncStream<Bool>.makeStream()
        let router = Router()
        router.onSlashCommand("/echo") { context, _ in
            await withTaskGroup { group in
                for _ in 0 ..< 20 {
                    group.addTask { await continuation.yield((try? context.ack()) != nil) }
                }
            }
        }

        #expect(try await status(of: SignedRequest.slashCommand(), from: router) == .ok)
        continuation.finish()
        #expect(await results.reduce(into: 0) { $0 += $1 ? 1 : 0 } == 1)
    }

    @Test func `an acknowledgement that could not be encoded can be tried again`() async throws {
        let router = Router()
        router.onViewSubmission("form") { context, _ in
            let table = TableBlock(rows: [[.rawNumber(.init(value: .nan))]])
            let view = View.modal(ModalView(title: "Test", blocks: [.table(table)]))
            await #expect(throws: EncodingError.self) { try await context.ack(responseAction: .update, view: view) }
            try await context.ack()
        }

        #expect(try await status(of: SignedRequest.viewSubmission(), from: router) == .ok)
    }

    @Test func `an acknowledgement after the handler ended throws`() async throws {
        let (contexts, continuation) = AsyncStream<SlackApp.Context>.makeStream()
        let router = Router()
        router.onSlashCommand("/echo") { context, _ in continuation.yield(context) }

        #expect(try await status(of: SignedRequest.slashCommand(), from: router) == .internalServerError)
        let context = try #require(await contexts.first { _ in true })
        await #expect(throws: Slack.Error.self) { try await context.ack() }
    }

    @Test(arguments: [true, false])
    func `onError can acknowledge a request whose handler threw`(acknowledges: Bool) async throws {
        let router = Router()
        router.onSlashCommand("/echo") { _, _ in throw Failure() }
        router.onError { context, _, _ in
            if acknowledges, case let .request(context) = context {
                try await context.ack()
            }
        }

        let expected: HTTPResponse.Status = acknowledges ? .ok : .internalServerError
        #expect(try await status(of: SignedRequest.slashCommand(), from: router) == expected)
    }

    private func status(of request: (HTTPRequest, Data), from router: Router) async throws -> HTTPResponse.Status {
        try await HTTPTestClient(waitingForHandlersOf: makeSlack(), router: router).handle(request.0, body: request.1).response.status
    }
}

/// Delivers a request in a task of its own, as a server that does not use structured concurrency does. Gives up after five
/// seconds.
private func deliverSeparately(
    _ request: (HTTPRequest, Data),
    to handle: @escaping HTTPServerHandler,
) -> Task<HTTPResponse.Status, any Error> {
    Task {
        try await withThrowingTaskGroup { group in
            group.addTask { try await handle(request.0, request.1).response.status }
            group.addTask {
                try await Task.sleep(for: .seconds(5))
                throw HTTPHandlerLifetimeTests.Failure()
            }
            defer { group.cancelAll() }
            return try #require(try await group.next())
        }
    }
}

private func makeSlack() -> Slack {
    Slack(transport: MockTransport(), configuration: .init(token: "xoxb-test", signingSecret: "secret"))
}

/// Runs tasks one at a time.
private final class SerialTaskExecutor: TaskExecutor {
    private let queue = DispatchQueue(label: "HTTPHandlerLifetimeTests")

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}
