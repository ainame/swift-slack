#if SocketMode
/// Decides whether and when Socket Mode connects again after an error.
///
/// Only an app that has connected once retries. An error before that is more likely a mistake in the app's
/// configuration or network setup, so it stops the app at launch, where it is noticed.
actor SocketModeReconnection {
    private var hasConnected = false
    private var failures = 0

    /// Records an established connection, so that the next error starts again from the shortest delay.
    func connected() {
        hasConnected = true
        failures = 0
    }

    /// The delay before connecting again, or `nil` when the app should stop with `error`.
    func delay(after error: any Error) -> Duration? {
        let openError = error as? SocketModeOpenError
        guard hasConnected, openError?.isTemporary ?? true else { return nil }
        // Apps that lost their connections together should not come back at the same moment.
        let delay = Self.maximumDelay(afterFailures: failures) * Double.random(in: 0.5 ... 1)
        failures += 1
        return max(delay, openError?.retryAfter ?? .zero)
    }

    /// Doubles from 1 second up to 30 seconds.
    static func maximumDelay(afterFailures failures: Int) -> Duration {
        .seconds(min(1 << min(failures, 5), 30))
    }
}
#endif
