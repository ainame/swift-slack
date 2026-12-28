/// How an app in HTTP mode responds to Slack.
public struct HTTPModeConfiguration: Sendable {
    /// Whether to run the handler to its end before responding to Slack.
    ///
    /// `ack()` then only decides the response, which is sent when the handler returns, so the whole handler has to finish
    /// within three seconds. If the handler throws, Slack gets a 500, even after an `ack()`. Work that the handler starts
    /// in a `Task` of its own is not waited for. Bolt for JavaScript and Python have the same option.
    public var processBeforeResponse: Bool

    /// Creates a configuration. Pass only the settings to change.
    public init(processBeforeResponse: Bool = false) {
        self.processBeforeResponse = processBeforeResponse
    }
}
