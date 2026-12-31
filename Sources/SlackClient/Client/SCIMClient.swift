#if SCIMAPI
import Foundation
import OpenAPIRuntime

/// A client for Slack's [SCIM API 2.0](https://docs.slack.dev/reference/scim-api/).
///
/// The SCIM API manages the users and groups of a Business+ or Enterprise organization. It needs a user token with
/// the `admin` scope, not the app's bot token, so it has its own client instead of being part of ``Slack/client``.
///
/// ```swift
/// let scim = SCIMClient(token: "xoxp-...", transport: AsyncHTTPClientTransport())
/// let users = try await scim.usersList(query: .init(count: 100)).ok.body.json.resources ?? []
/// ```
public struct SCIMClient: Sendable {
    let client: any SCIMAPIProtocol

    /// Creates a client.
    ///
    /// - Parameters:
    ///   - serverURL: The URL of the API. For GovSlack, use the same path on `api.slack-gov.com`.
    ///   - token: The user token to send with every request.
    ///   - transport: The transport that performs the HTTP requests.
    ///   - middlewares: Middlewares to call before the transport.
    ///   - userAgent: The user agent to send with every request.
    public init(
        serverURL: URL = Self.defaultServerURL,
        token: String,
        transport: any ClientTransport,
        middlewares: [any ClientMiddleware] = [],
        userAgent: String? = nil,
    ) {
        client = Client(
            serverURL: serverURL,
            transport: transport,
            middlewares: middlewares + [RequestMiddlware(configuration: .init(token: token, userAgent: userAgent))],
        )
    }
}
#endif
