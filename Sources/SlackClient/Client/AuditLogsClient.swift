#if AuditLogsAPI
import Foundation
import OpenAPIRuntime

/// A client for Slack's [Audit Logs API](https://docs.slack.dev/reference/audit-logs-api/).
///
/// The Audit Logs API reads the audit events of an Enterprise organization. It needs the user token of an owner of
/// the organization with the `auditlogs:read` scope, not the app's bot token, so it has its own client instead of
/// being part of ``Slack/client``.
///
/// ```swift
/// let auditLogs = AuditLogsClient(token: "xoxp-...", transport: AsyncHTTPClientTransport())
/// let logins = try await auditLogs.getLogs(query: .init(action: ["user_login"])).ok.body.json.entries ?? []
/// ```
public struct AuditLogsClient: Sendable {
    let client: any AuditLogsAPIProtocol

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
