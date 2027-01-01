import Foundation

/// A response that doesn't confirm a message sent to an incoming webhook.
///
/// Slack confirms a message with status code `200` and the text `ok`.
public struct IncomingWebhookError: Error, Equatable {
    /// The HTTP status code, such as `404`.
    ///
    /// It is `200` when something other than Slack's confirmation came back, such as a web page after a redirect.
    public var statusCode: Int

    /// The start of the response's text, such as `invalid_blocks` or `no_team`, or empty if it couldn't be read.
    public var message: String

    /// How long to wait before sending again, when Slack rate limits the webhook with status code `429`.
    public var retryAfter: Duration?

    public init(statusCode: Int, message: String, retryAfter: Duration? = nil) {
        self.statusCode = statusCode
        self.message = message
        self.retryAfter = retryAfter
    }
}

extension IncomingWebhookError: LocalizedError {
    public var errorDescription: String? {
        "Slack did not confirm the webhook message (HTTP \(statusCode)): \(message)"
    }
}
