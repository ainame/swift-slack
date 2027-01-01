import Foundation
import HTTPTypes
import OpenAPIRuntime
@_exported import SlackBlockKit

/// Posts messages to a Slack [incoming webhook](https://docs.slack.dev/messaging/sending-messages-using-incoming-webhooks/).
///
/// The webhook URL is the only credential, so no bot token is needed. Anyone who has the URL can post to its
/// channel, so keep it out of source control and logs.
public struct IncomingWebhookClient: Sendable {
    private let url: URL
    private let transport: any ClientTransport

    /// Creates a client that sends requests with `URLSession`.
    ///
    /// - Parameter url: The webhook URL that Slack issued, such as `https://hooks.slack.com/services/...`.
    public init(url: URL) {
        self.init(url: url, transport: URLSessionTransport())
    }

    /// Creates a client that sends requests with the given transport.
    ///
    /// - Parameters:
    ///   - url: The webhook URL that Slack issued, such as `https://hooks.slack.com/services/...`.
    ///   - transport: The transport to use, such as `AsyncHTTPClientTransport` on a server or a fake in tests.
    public init(url: URL, transport: any ClientTransport) {
        self.url = url
        self.transport = transport
    }

    /// Posts a message to the webhook's channel.
    ///
    /// Slack doesn't return the timestamp of the message, so it can't be updated or deleted later. Use
    /// `chat.postMessage` in `SlackClient` for that.
    ///
    /// - Parameters:
    ///   - text: The message text. With `blocks`, Slack shows it in notifications instead of the message body.
    ///   - blocks: The Block Kit blocks that make up the message body.
    ///   - threadTs: The timestamp of a parent message to reply to.
    ///   - unfurlLinks: Whether to show previews of links to text-based content.
    ///   - unfurlMedia: Whether to show previews of links to media.
    /// - Throws: ``IncomingWebhookError`` when Slack rejects the message, or the transport's error when the request
    ///   fails.
    public func send(
        text: String,
        blocks: [Block]? = nil,
        threadTs: String? = nil,
        unfurlLinks: Bool? = nil,
        unfurlMedia: Bool? = nil,
    ) async throws {
        let payload = Payload(
            text: text,
            blocks: blocks,
            threadTs: threadTs,
            unfurlLinks: unfurlLinks,
            unfurlMedia: unfurlMedia,
        )
        let body = try JSONEncoder().encode(payload)

        // A transport appends the request's path to the base URL.
        guard var base = URLComponents(url: url, resolvingAgainstBaseURL: true) else { throw URLError(.badURL) }
        let path = base.percentEncodedPath + (base.percentEncodedQuery.map { "?\($0)" } ?? "")
        base.percentEncodedPath = ""
        base.percentEncodedQuery = nil
        guard let baseURL = base.url else { throw URLError(.badURL) }

        let (response, responseBody) = try await transport.send(
            HTTPRequest(
                method: .post,
                scheme: nil,
                authority: nil,
                path: path,
                headerFields: [.contentType: "application/json"],
            ),
            body: HTTPBody(body),
            baseURL: baseURL,
            operationID: "incomingWebhook",
        )
        guard response.status.code == 200 else {
            let message = if let responseBody {
                try await String(collecting: responseBody, upTo: .max)
            } else {
                ""
            }
            throw IncomingWebhookError(
                statusCode: response.status.code,
                message: message,
                retryAfter: response.headerFields[.retryAfter].flatMap { Int($0) }.map { .seconds($0) },
            )
        }
    }
}

extension IncomingWebhookClient {
    private struct Payload: Encodable {
        var text: String
        var blocks: [Block]?
        var threadTs: String?
        var unfurlLinks: Bool?
        var unfurlMedia: Bool?

        enum CodingKeys: String, CodingKey {
            case text
            case blocks
            case threadTs = "thread_ts"
            case unfurlLinks = "unfurl_links"
            case unfurlMedia = "unfurl_media"
        }
    }
}
