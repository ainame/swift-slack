#if SocketMode
import SlackClient

extension Slack {
    package func openSocketModeConnection() async throws -> String {
        guard let socketModeClient else {
            throw Error.genericError("apps.connections.open requires an app-level token with connections:write")
        }
        let response = try await socketModeClient.appsConnectionsOpen(body: .json(.init())).ok.body.json
        guard response.ok else {
            throw Error.genericError("apps.connections.open failed: \(response.error ?? "unknown_error")")
        }
        guard let url = response.url, !url.isEmpty else {
            throw Error.genericError("apps.connections.open succeeded but returned no connection URL")
        }
        return url
    }
}
#endif
