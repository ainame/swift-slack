import Foundation
import HTTPTypes
import Logging
@testable import SlackApp
import SlackClient

/// Runs an app over HTTP whose server is `serve`. Returns once every handler has finished.
func run(
    _ router: Router,
    slack: Slack = Slack(transport: MockTransport(), configuration: .init(token: "xoxb-test", signingSecret: "secret")),
    configuration: HTTPModeConfiguration = .init(),
    logger: Logger? = nil,
    serve: @escaping @Sendable (@escaping HTTPServerHandler) async throws -> Void,
) async throws {
    let mode = SlackApp.Mode.http(ClosureAdapter(serve: serve), configuration: configuration, logger: logger)
    try await SlackApp(slack: slack, router: router, mode: mode).run()
}

struct ClosureAdapter: HTTPServerAdapter {
    let serve: @Sendable (@escaping HTTPServerHandler) async throws -> Void

    func run(handler: @escaping HTTPServerHandler) async throws {
        try await serve(handler)
    }
}

/// Delivers requests to an app.
struct HTTPTestClient {
    private let send: HTTPServerHandler

    /// Delivers requests to the running app that `handler` belongs to. `handle` returns as soon as there is a response.
    init(runningApp handler: @escaping HTTPServerHandler) {
        send = handler
    }

    /// Runs a separate app for each request. `handle` returns once that app's handler has finished, so that a test can
    /// check what it did.
    init(waitingForHandlersOf slack: Slack, router: Router) {
        let router = Router.FixedRouter(from: router)
        send = { request, body in
            let (responses, continuation) = AsyncStream<(response: HTTPResponse, body: Data?)>.makeStream()
            try await AppHTTPHandler(slack: slack, router: router).run(with: ClosureAdapter { handle in
                try await continuation.yield(handle(request, body))
            })
            for await response in responses {
                return response
            }
            throw CancellationError()
        }
    }

    func handle(_ request: HTTPRequest, body: Data) async throws -> (response: HTTPResponse, body: Data?) {
        try await send(request, body)
    }
}

/// Opens once and stays open.
actor Gate {
    private(set) var isOpen = false
    private let (changes, continuation) = AsyncStream<Never>.makeStream()

    func open() {
        isOpen = true
        continuation.finish()
    }

    /// Waits until the gate opens. Returns `false` if it has not after five seconds, or once the task is cancelled.
    nonisolated func opens() async -> Bool {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { for await _ in self.changes {} }
            group.addTask { try? await Task.sleep(for: .seconds(5)) }
            await group.next()
            group.cancelAll()
        }
        return await isOpen
    }
}

/// Signed requests as Slack sends them.
enum SignedRequest {
    static func messageEvent() -> (HTTPRequest, Data) {
        signed(
            #"{"team_id":"T123","api_app_id":"A123","event":{"type":"message","channel":"C123","channel_type":"channel","event_ts":"123","team":"T123","text":"hello","ts":"123","user":"U123"},"type":"event_callback","event_id":"Ev123","event_time":123}"#,
            contentType: "application/json",
        )
    }

    static func functionExecuted() -> (HTTPRequest, Data) {
        signed(
            #"{"team_id":"T123","api_app_id":"A123","event":{"type":"function_executed","function":{"id":"Fn1","callback_id":"step","input_parameters":[]},"inputs":{},"function_execution_id":"Fx1"},"type":"event_callback","event_id":"Ev123","event_time":123}"#,
            contentType: "application/json",
        )
    }

    static func slashCommand() -> (HTTPRequest, Data) {
        signed(
            "command=%2Fecho&text=hello&response_url=https%3A%2F%2Fhooks.slack.com%2Fcommands%2F123%2F456&trigger_id=trigger&user_id=U123&user_name=tester&channel_id=C123&channel_name=general&team_id=T123&team_domain=example&is_enterprise_install=false&api_app_id=A123",
            contentType: "application/x-www-form-urlencoded",
        )
    }

    static func viewSubmission() -> (HTTPRequest, Data) {
        let json = #"{"type":"view_submission","user":{"id":"U123"},"team":{"id":"T123","domain":"example"},"api_app_id":"A123","view":{"id":"V123","team_id":"T123","type":"modal","callback_id":"form","title":{"type":"plain_text","text":"Test"},"blocks":[],"state":{"values":{}}}}"#
        return signed(
            "payload=" + json.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!,
            contentType: "application/x-www-form-urlencoded",
        )
    }

    private static func signed(_ body: String, contentType: String) -> (HTTPRequest, Data) {
        signedRequest(
            secret: "secret",
            method: .post,
            path: "/slack/events",
            contentType: contentType,
            body: Data(body.utf8),
            timestamp: currentTimestamp(),
        )
    }
}
