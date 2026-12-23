#if SocketMode
@testable import SlackApp
import Testing

struct SocketModeReconnectionTests {
    private struct Failure: Error {}

    @Test
    func `the delay doubles up to 30 seconds`() {
        let delays = (0 ..< 8).map { SocketModeReconnection.maximumDelay(afterFailures: $0) }
        #expect(delays == [1, 2, 4, 8, 16, 30, 30, 30].map { .seconds($0) })
    }

    @Test
    func `consecutive failures wait longer until a connection succeeds`() async throws {
        let reconnection = SocketModeReconnection()
        await reconnection.connected()
        for maximum in [1, 2, 4] {
            let delay = try #require(await reconnection.delay(after: Failure()))
            #expect(delay >= .seconds(maximum) / 2 && delay <= .seconds(maximum))
        }
        await reconnection.connected()
        #expect(try #require(await reconnection.delay(after: Failure())) <= .seconds(1))
    }

    @Test
    func `the delay is at least what Slack asked for`() async {
        let reconnection = SocketModeReconnection()
        await reconnection.connected()
        let error = SocketModeOpenError(underlying: Failure(), isTemporary: true, retryAfter: .seconds(120))
        #expect(await reconnection.delay(after: error) == .seconds(120))
    }

    @Test
    func `errors before the first connection and permanent errors are not retried`() async {
        let reconnection = SocketModeReconnection()
        #expect(await reconnection.delay(after: Failure()) == nil)
        await reconnection.connected()
        #expect(await reconnection.delay(after: SocketModeOpenError(underlying: Failure(), isTemporary: false)) == nil)
    }
}
#endif
