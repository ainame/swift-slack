/// How an app in Socket Mode handles disconnections, handler errors and load.
public struct SocketModeConfiguration: Sendable {
    /// Whether ``SlackApp`` connects again when the current connection ends.
    ///
    /// After an error, such as a network failure, it waits before each attempt: up to 1 second at first, doubling up
    /// to 30 seconds, or longer if Slack asks for it. `SlackApp.run()` still throws an error that occurs before the
    /// first connection, or one that retrying cannot fix, such as a revoked app-level token.
    public var autoReconnectWhenDisconnected: Bool

    /// Whether ``SlackApp`` keeps running when a handler throws. The error is logged either way. When `false`,
    /// `SlackApp.run()` throws it.
    ///
    /// Errors in lower layers, such as the following, are not affected by this setting. See
    /// ``autoReconnectWhenDisconnected`` for how they are handled.
    ///
    /// * WebSocket library (WSClient)
    /// * Networking failure for WebSocket
    ///
    /// Messages that fail to decode are always logged and skipped, regardless of this setting. As in HTTP mode,
    /// Events API envelopes are acknowledged, and interactive requests and slash commands are not, so Slack
    /// shows the user an error. Please report them to get them fixed.
    public var recoverFromAppError: Bool

    /// How often to ping Slack. Must be greater than zero.
    ///
    /// A connection that has not answered by the next ping is closed, and replaced with
    /// ``autoReconnectWhenDisconnected``. A shorter interval notices a lost connection sooner but also drops slow
    /// connections more easily.
    public var pingInterval: Duration

    /// How many handlers can run at the same time. Must be greater than zero.
    ///
    /// A handler counts until it returns, even after `ack()`. Raise the limit when handlers run for a long time, for
    /// example while they stream a reply from a language model.
    ///
    /// While all of them are busy:
    ///
    /// * Interactions and slash commands are not acknowledged, so Slack shows the user an error.
    /// * Up to 64 events are acknowledged and wait in memory. They are lost if the process ends.
    /// * Further events are not acknowledged, so Slack may deliver them again.
    public var maxConcurrentHandlers: Int

    /// Creates a configuration. Pass only the settings to change.
    public init(
        autoReconnectWhenDisconnected: Bool = true,
        recoverFromAppError: Bool = true,
        pingInterval: Duration = .seconds(10),
        maxConcurrentHandlers: Int = 64,
    ) {
        self.autoReconnectWhenDisconnected = autoReconnectWhenDisconnected
        self.recoverFromAppError = recoverFromAppError
        self.pingInterval = pingInterval
        self.maxConcurrentHandlers = maxConcurrentHandlers
    }
}
