#if SocketMode
/// Runs `body` and the handlers it submits in one task group, and returns when all of them finish.
///
/// Handlers run in this group rather than in one per connection, so that a handler still running when a
/// connection ends neither delays the next connection nor is cancelled with the old one.
func withSocketModeHandlerSlots(
    limit: Int,
    queueLimit: Int,
    _ body: @escaping @Sendable (SocketModeHandlerSlots) async throws -> Void,
) async throws {
    let (workers, continuation) = AsyncStream<SocketModeHandlerSlots.Handler>.makeStream()
    let slots = SocketModeHandlerSlots(limit: limit, queueLimit: queueLimit) { continuation.yield($0) }
    try await withThrowingDiscardingTaskGroup { group in
        group.addTask {
            defer { continuation.finish() }
            try await body(slots)
        }
        for await worker in workers {
            group.addTask(operation: worker)
        }
    }
}

/// Limits the handlers of an app across its connections, because a handler can outlive the connection that
/// delivered its request. The reader never waits for a handler. Only automatically acknowledged events can queue.
actor SocketModeHandlerSlots {
    typealias Handler = @Sendable () async throws -> Void

    private let limit: Int
    private let queueLimit: Int
    private let startWorker: @Sendable (@escaping Handler) -> Void
    private var running = 0
    private var reservations = 0
    private var pending: [Handler] = []

    /// `startWorker` receives a worker to run in a new task.
    init(limit: Int, queueLimit: Int, startWorker: @escaping @Sendable (@escaping Handler) -> Void) {
        precondition(limit > 0 && queueLimit >= 0)
        self.limit = limit
        self.queueLimit = queueLimit
        self.startWorker = startWorker
    }

    /// Reserve room before suspending for the ACK. A worker can finish during the write,
    /// so choose between starting and queueing only after it succeeds.
    func submit(
        acknowledge: (@Sendable () async throws -> Void)? = nil,
        operation: @escaping Handler,
    ) async throws -> Bool {
        try Task.checkCancellation()
        let queueCapacity = acknowledge == nil ? 0 : queueLimit
        // Adding to `limit` instead would overflow when it is `Int.max`.
        guard running + reservations + pending.count - queueCapacity < limit else { return false }
        do {
            reservations += 1
            defer { reservations -= 1 }
            try await acknowledge?()
        }

        guard running < limit else {
            pending.append(operation)
            return true
        }
        running += 1
        // Cancellation only goes from a parent task to its children, never back up. Errors do go up.
        // So each handler gets a child task of its own. Without it, a handler that cancels its own task would cancel
        // this worker, and `checkCancellation()` would throw before the next queued event.
        startWorker {
            var next: Handler? = operation
            while let handler = next {
                try Task.checkCancellation()
                try await withThrowingDiscardingTaskGroup { group in
                    group.addTask(operation: handler)
                }
                next = await self.nextHandler()
            }
        }
        return true
    }

    private func nextHandler() -> Handler? {
        if !pending.isEmpty {
            return pending.removeFirst()
        }
        running -= 1
        return nil
    }
}
#endif
