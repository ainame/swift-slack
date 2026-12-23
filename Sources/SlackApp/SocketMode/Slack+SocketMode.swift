#if SocketMode
import SlackClient

extension Slack {
    package func openSocketModeConnection() async throws(SocketModeOpenError) -> String {
        guard let socketModeClient else {
            throw .permanent("apps.connections.open requires an app-level token with connections:write")
        }

        let output: Operations.AppsConnectionsOpen.Output
        do {
            output = try await socketModeClient.appsConnectionsOpen(body: .json(.init()))
        } catch {
            throw SocketModeOpenError(underlying: error, isTemporary: true)
        }

        let response: Components.Schemas.AppsConnectionsOpenResponse
        do {
            response = try output.ok.body.json
        } catch {
            guard case let .undocumented(statusCode, payload) = output else {
                throw SocketModeOpenError(underlying: error, isTemporary: true)
            }
            let retryAfter = payload.headerFields
                .first { $0.name.canonicalName == "retry-after" }
                .flatMap { Int($0.value) }
            throw SocketModeOpenError(
                underlying: error,
                isTemporary: statusCode == 429 || statusCode >= 500,
                retryAfter: retryAfter.map { .seconds($0) },
            )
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
package struct SocketModeOpenError: Error {
    /// The error that `SlackApp.run()` throws when the app stops.
    package let underlying: any Error
    /// Whether the same call can succeed later without a change to the app or its token.
    package let isTemporary: Bool
    /// How long Slack asked to wait, from the `Retry-After` header.
    package let retryAfter: Duration?

    package init(underlying: any Error, isTemporary: Bool, retryAfter: Duration? = nil) {
        self.underlying = underlying
        self.isTemporary = isTemporary
        self.retryAfter = retryAfter
    }

    /// The Web API errors that report a problem on Slack's side. Any other error, such as `invalid_auth`, stops the app.
    static let temporaryCodes: Set<String> = [
        "fatal_error", "internal_error", "ratelimited", "request_timeout", "service_unavailable",
    ]

    static func permanent(_ message: String) -> Self {
        .init(underlying: Slack.Error.genericError(message), isTemporary: false)
    }
}
#endif
