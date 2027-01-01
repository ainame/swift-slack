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

    /// Creates a client for one webhook.
    ///
    /// - Parameters:
    ///   - url: The webhook URL that Slack issued, such as `https://hooks.slack.com/services/...`.
    ///   - transport: The transport to use, such as `AsyncHTTPClientTransport`, or a fake in tests.
    public init(url: URL, transport: any ClientTransport) {
        self.url = url
        self.transport = transport
    }

    /// Posts a message to the webhook's channel.
    ///
    /// A webhook doesn't return the timestamp of the message, and can't update or delete it. If you need to do that
    /// later, post with `chat.postMessage` in `SlackClient` instead.
    ///
    /// - Parameters:
    ///   - text: The message text. With `blocks`, Slack shows it in notifications instead of the message body.
    ///   - blocks: The Block Kit blocks that make up the message body.
    ///   - threadTs: The timestamp of a parent message to reply to.
    ///   - unfurlLinks: Whether to show previews of links to text-based content.
    ///   - unfurlMedia: Whether to show previews of links to media.
    /// - Throws: ``IncomingWebhookError`` when Slack doesn't confirm the message, or the transport's error when the
    ///   request fails. A transport's error can contain the webhook URL, so don't print it to a log as is.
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
                headerFields: [.contentType: "application/json", .contentLength: String(body.count)],
            ),
            body: HTTPBody(body),
            baseURL: baseURL,
            operationID: "incomingWebhook",
        )
        let message = try await Self.message(of: response, body: responseBody)
        // A transport can follow a redirect to a page that answers 200, so the status alone doesn't confirm the message.
        guard response.status.code == 200, message == "ok" else {
            throw IncomingWebhookError(
                statusCode: response.status.code,
                message: message,
                retryAfter: response.headerFields[.retryAfter].flatMap { UInt($0) }.map { .seconds($0) },
            )
        }
    }

    private static func message(of response: HTTPResponse, body: HTTPBody?) async throws -> String {
        let maxLength = 1024
        var data = Data()
        do {
            if let body {
                for try await chunk in body {
                    data.append(contentsOf: chunk.prefix(maxLength - data.count))
                    if data.count == maxLength {
                        break
                    }
                }
            }
        } catch {
            try Task.checkCancellation()
            // Any other status is a failure whatever the body says. With 200, whether Slack posted the message is unknown.
            if response.status.code == 200 {
                throw error
            }
        }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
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
