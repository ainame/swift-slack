import Foundation
import HTTPTypes

public typealias HTTPServerHandler =
    @Sendable (_ request: HTTPRequest, _ body: Foundation.Data) async throws -> (response: HTTPResponse, body: Foundation.Data?)

/// A server that receives Slack's requests for ``SlackApp/SlackApp`` in HTTP mode.
public protocol HTTPServerAdapter: Sendable {
    /// Serves requests, and responds to each with what `handler` returns. Return only once the server has stopped, even
    /// if it runs in tasks of its own.
    ///
    /// `handler` returns as soon as there is a response for Slack, while the app may still be working on the request.
    /// When this method returns, the app finishes that work, and answers later events, interactions and slash commands with
    /// a 503. When it throws, the app cancels that work.
    func run(handler: @escaping HTTPServerHandler) async throws
}
