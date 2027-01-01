/// A response in which Slack rejected a message sent to an incoming webhook.
public struct IncomingWebhookError: Error, Equatable {
    /// The HTTP status code, such as `404`.
    public var statusCode: Int

    /// The error text that Slack returned, such as `invalid_blocks` or `no_team`.
    public var message: String

    /// How long to wait before sending again, when Slack rate limits the webhook with status code `429`.
    public var retryAfter: Duration?

    public init(statusCode: Int, message: String, retryAfter: Duration? = nil) {
        self.statusCode = statusCode
        self.message = message
        self.retryAfter = retryAfter
    }
}
