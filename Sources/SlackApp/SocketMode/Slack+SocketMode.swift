#if SocketMode
import HTTPTypes
import SlackClient

extension Slack {
    func openSocketModeConnection() async throws(SocketModeOpenError) -> String {
        guard let socketModeClient else {
            throw .permanent("apps.connections.open requires an app-level token with connections:write")
        }

        let response: Components.Schemas.AppsConnectionsOpenResponse
        var isTemporary = true
        var retryAfter: Duration?
        do {
            let output = try await socketModeClient.appsConnectionsOpen(body: .json(.init()))
            if case let .undocumented(statusCode, payload) = output {
                isTemporary = statusCode == 429 || statusCode >= 500
                retryAfter = payload.headerFields[.retryAfter].flatMap { Int($0) }.map { .seconds($0) }
            }
            response = try output.ok.body.json
        } catch {
            throw SocketModeOpenError(underlying: error, isTemporary: isTemporary, retryAfter: retryAfter)
        }

        guard response.ok else {
            let code = response.error ?? "unknown_error"
            throw SocketModeOpenError(
                underlying: Error.genericError("apps.connections.open failed: \(code)"),
                isTemporary: SocketModeOpenError.temporaryCodes.contains(code),
            )
        }
        guard let url = response.url, !url.isEmpty else {
            throw .permanent("apps.connections.open succeeded but returned no connection URL")
        }
        return url
    }
}

/// A failed `apps.connections.open`, with what decides whether to call it again.
struct SocketModeOpenError: Error {
    /// The error that `SlackApp.run()` throws when the app stops.
    let underlying: any Error
    /// Whether the same call can succeed later without a change to the app or its token.
    let isTemporary: Bool
    /// How long Slack asked to wait, from the `Retry-After` header.
    var retryAfter: Duration?

    /// The Web API errors that report a problem on Slack's side. Any other error, such as `invalid_auth`, stops the app.
    static let temporaryCodes: Set<String> = [
        "fatal_error", "internal_error", "ratelimited", "request_timeout", "service_unavailable",
    ]

    static func permanent(_ message: String) -> Self {
        .init(underlying: Slack.Error.genericError(message), isTemporary: false)
    }
}
#endif
