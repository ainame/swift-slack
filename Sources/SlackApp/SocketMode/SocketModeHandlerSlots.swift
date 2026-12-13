#if SocketMode
/// One reader submits work. Each child returns its slot even when it throws.
/// Keeping the discarding group lets child failures cancel an idle reader immediately.
struct SocketModeHandlerSlots {
    private var available: AsyncStream<Void>.Iterator
    private let returned: AsyncStream<Void>.Continuation

    init(limit: Int) {
        precondition(limit > 0)
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(limit))
        for _ in 0 ..< limit {
            continuation.yield(())
        }
        available = stream.makeAsyncIterator()
        returned = continuation
    }

    mutating func submit(
        to group: inout ThrowingDiscardingTaskGroup<any Error>,
        operation: @escaping @Sendable () async throws -> Void,
    ) async throws {
        guard await available.next() != nil else { throw CancellationError() }
        try Task.checkCancellation()
        group.addTask { [returned] in
            defer { returned.yield(()) }
            try await operation()
        }
    }
}
#endif
