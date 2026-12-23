public struct SocketModeOptions: OptionSet, RawRepresentable, Sendable {
    /// If enabled, ``SlackApp`` will automatically re-connect when the current connection ends.
    ///
    /// After an error, such as a network failure, it waits before each attempt: up to 1 second at first, doubling up
    /// to 30 seconds, or longer if Slack asks for it. `SlackApp.run()` still throws an error that occurs before the
    /// first connection, or one that retrying cannot fix, such as a revoked app-level token.
    public static let autoReconnectWhenDisconnected = SocketModeOptions(rawValue: 1 << 0)

    /// If enabled, ``SlackApp`` will not propagate app-level errors to the caller and will continue
    /// waiting for the next message automatically.
    ///
    /// Errors in lower layers, such as the following, are not affected by this option. See
    /// ``autoReconnectWhenDisconnected`` for how they are handled.
    ///
    /// * WebSocket library (WSClient)
    /// * Networking failure for WebSocket
    ///
    /// Messages that fail to decode are always logged and skipped, regardless of this option. As in HTTP mode,
    /// Events API envelopes are acknowledged, and interactive requests and slash commands are not, so Slack
    /// shows the user an error. Please report them to get them fixed.
    public static let recoverFromAppError = SocketModeOptions(rawValue: 1 << 1)

    public let rawValue: Int
    public init(rawValue: Int) {
        self.rawValue = rawValue
    }
}
