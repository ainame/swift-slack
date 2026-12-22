#if SocketMode
/// Limits the handlers of an app across its connections, because a handler can outlive the connection that
/// delivered its request. The reader never waits for a handler. Only automatically acknowledged events can queue.
actor SocketModeHandlerSlots {
    typealias Handler = @Sendable () async throws -> Void

    private let limit: Int
    private let queueLimit: Int
    private var running = 0
    private var reservations = 0
    private var pending: [Handler] = []

    init(limit: Int, queueLimit: Int) {
        precondition(limit > 0 && queueLimit >= 0)
        self.limit = limit
        self.queueLimit = queueLimit
    }

    /// Reserve room before suspending for the ACK. A worker can finish during the write,
    /// so choose between starting and queueing only after it succeeds.
    ///
    /// `startWorker` receives a worker to run in a new task. The worker runs `operation`, then queued handlers.
    nonisolated func submit(
        startWorker: (@escaping Handler) -> Void,
        acknowledge: (@Sendable () async throws -> Void)? = nil,
        operation: @escaping Handler,
    ) async throws -> Bool {
        try Task.checkCancellation()
        guard await reserve(canQueue: acknowledge != nil) else { return false }
        do {
            try await acknowledge?()
        } catch {
            await releaseReservation()
            throw error
        }
        if await needsWorker(operation) {
            startWorker {
                var next: Handler? = operation
                while let handler = next {
                    try Task.checkCancellation()
                    try await handler()
                    next = await self.nextHandler()
                }
            }
        }
        return true
    }

    private func reserve(canQueue: Bool) -> Bool {
        guard running + reservations + pending.count < limit + (canQueue ? queueLimit : 0) else { return false }
        reservations += 1
        return true
    }

    private func releaseReservation() {
        reservations -= 1
    }

    private func needsWorker(_ handler: @escaping Handler) -> Bool {
        releaseReservation()
        if running < limit {
            running += 1
            return true
        }
        pending.append(handler)
        return false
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
