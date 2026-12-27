#if Events && WebAPI_Functions
import Foundation
import HTTPTypes
import OpenAPIRuntime
@testable import SlackApp
import SlackClient
import Testing

/// Delivers requests over HTTP and checks the Web API requests that a custom step makes.
struct CustomStepTests {
    @Test func `completes the step with typed outputs and its own token`() async throws {
        let api = RecordingTransport()
        let router = Router()
        router.onFunction(CreateTicket.self) { context, inputs in
            #expect(context.executionId == "Fx1")
            #expect(inputs == .init(title: "hey", amount: 2))
            return .complete(.init(ticketId: "T-1"))
        }

        try await deliverStep(to: router, api: api)

        let call = try #require(await api.calls.only)
        #expect(call.operation == "functionsCompleteSuccess")
        #expect(call.authorization == ["Bearer xwfp-step"])
        #expect(call.form["function_execution_id"] == "Fx1")
        #expect(call.form["outputs"] == #"{"ticket_id":"T-1"}"#)
    }

    @Test func `runs a step whose number parameter has decimal bounds`() async throws {
        let api = RecordingTransport()
        let router = Router()
        router.onFunction(CreateTicket.self) { context, _ in
            let parameter = context.event.function?.inputParameters?.first
            #expect(parameter?.minimum == 0.5)
            #expect(parameter?.maximum == 26.2)
            return .complete(.init(ticketId: "T-1"))
        }

        try await deliverStep(to: router, api: api, parameters: """
        [{ "type": "number", "name": "amount", "title": "Amount", "is_required": false, "minimum": 0.5, "maximum": 26.2 }]
        """)

        #expect(await api.calls.map(\.operation) == ["functionsCompleteSuccess"])
    }

    @Test func `reports a returned failure`() async throws {
        let api = RecordingTransport()
        let router = Router()
        router.onFunction(CreateTicket.self) { _, _ in .fail(error: "No tickets left") }

        try await deliverStep(to: router, api: api)

        let call = try #require(await api.calls.only)
        #expect(call.operation == "functionsCompleteError")
        #expect(call.form["error"] == "No tickets left")
    }

    @Test func `a deferred step stays open`() async throws {
        let api = RecordingTransport()
        let router = Router()
        router.onFunction(CreateTicket.self) { _, _ in .deferred }

        try await deliverStep(to: router, api: api)

        #expect(await api.calls.isEmpty)
    }

    @Test func `inputs that do not decode fail the step and reach onError`() async throws {
        let api = RecordingTransport()
        let errors = Recorder<String>()
        let router = Router()
        router.onFunction(CreateTicket.self) { _, _ in
            Issue.record("The handler must not run")
            return .deferred
        }
        router.onError { _, _, error in await errors.append("\(type(of: error))") }

        try await deliverStep(to: router, api: api, inputs: #"{"amount": 2}"#)

        #expect(await api.calls.map(\.operation) == ["functionsCompleteError"])
        #expect(await errors.values == ["DecodingError"])
    }

    @Test func `a thrown error fails the step without its description`() async throws {
        struct SecretError: Error { let detail = "secret" }
        let api = RecordingTransport()
        let errors = Recorder<String>()
        let router = Router()
        router.onFunction(CreateTicket.self) { _, _ in throw SecretError() }
        router.onError { _, _, error in await errors.append("\(type(of: error))") }

        try await deliverStep(to: router, api: api)

        let call = try #require(await api.calls.only)
        #expect(call.operation == "functionsCompleteError")
        #expect(call.form["error"]?.contains("secret") == false)
        #expect(await errors.values == ["SecretError"])
    }

    @Test func `cancellation of work inside the handler fails the step`() async throws {
        let api = RecordingTransport()
        let router = Router()
        // The task that runs the handler is not cancelled here.
        router.onFunction(CreateTicket.self) { _, _ in throw CancellationError() }

        try await deliverStep(to: router, api: api)

        #expect(await api.calls.map(\.operation) == ["functionsCompleteError"])
    }

    @Test(arguments: [.complete(.init(ticketId: "T-1")), .fail(error: "Interrupted"), nil] as [SlackApp.FunctionResult<CreateTicket.Outputs>?])
    private func `a cancelled handler leaves the step open`(result: SlackApp.FunctionResult<CreateTicket.Outputs>?) async throws {
        let api = RecordingTransport()
        let router = Router()
        router.onFunction(CreateTicket.self) { _, _ in
            withUnsafeCurrentTask { $0?.cancel() }
            guard let result else { throw CancellationError() }
            return result
        }

        // A task of its own, so that the cancellation does not reach the test.
        try await Task { try await deliverStep(to: router, api: api) }.value

        #expect(await api.calls.isEmpty)
    }

    @Test func `a rejected completion reaches onError and is not reported as a failed step`() async throws {
        let api = RecordingTransport(response: #"{"ok": false, "error": "function_execution_not_found"}"#)
        let errors = Recorder<String>()
        let router = Router()
        router.onFunction(CreateTicket.self) { _, _ in .complete(.init(ticketId: "T-1")) }
        router.onError { _, _, error in await errors.append("\(error)") }

        try await deliverStep(to: router, api: api)

        #expect(await api.calls.map(\.operation) == ["functionsCompleteSuccess"])
        #expect(try #require(await errors.values.only).contains("function_execution_not_found"))
    }

    @Test func `outputs that are not an object fail the step`() async throws {
        enum ListStep: SlackFunction {
            static let callbackId = "create_ticket"
            struct Inputs: Decodable {}
            typealias Outputs = [String]
        }
        let api = RecordingTransport()
        let router = Router()
        router.onFunction(ListStep.self) { _, _ in .complete(["T-1"]) }

        try await deliverStep(to: router, api: api)

        #expect(await api.calls.map(\.operation) == ["functionsCompleteError"])
    }

    @Test func `an event without a token uses the app's token`() async throws {
        let api = RecordingTransport()
        let router = Router()
        router.onFunction(CreateTicket.self) { _, _ in .complete(.init(ticketId: "T-1")) }

        try await deliverStep(to: router, api: api, token: nil)

        #expect(await api.calls.only?.authorization == ["Bearer xoxb-app"])
    }

    @Test func `the matching step runs before event handlers, which receive other steps`() async throws {
        let handled = Recorder<String>()
        let router = Router()
        router.onEvent { _, _ in await handled.append("any event") }
        router.onEvent(FunctionExecutedEvent.self) { _, _, _ in await handled.append("event") }
        router.onFunction(CreateTicket.self) { _, _ in
            await handled.append("step")
            return .deferred
        }

        try await deliverStep(to: router, api: RecordingTransport())
        try await deliverStep(to: router, api: RecordingTransport(), callbackId: "other")

        #expect(await handled.values == ["step", "event"])
    }

    @Test func `a modal submission finishes the step with the submission's token`() async throws {
        let api = RecordingTransport()
        let router = Router()
        router.onViewSubmission("ticket_form") { context, _ in
            try await context.ack()
            try await context.function(CreateTicket.self).complete(.init(ticketId: "T-2"))
        }

        let response = try await deliverSubmission(to: router, api: api, step: "create_ticket")

        #expect(response.status == .ok)
        let call = try #require(await api.calls.only)
        #expect(call.operation == "functionsCompleteSuccess")
        #expect(call.authorization == ["Bearer xwfp-view"])
        #expect(call.form["function_execution_id"] == "Fx2")
        #expect(call.form["outputs"] == #"{"ticket_id":"T-2"}"#)
    }

    #if WebAPI_Views
    @Test func `a button of a step opens a modal with its interactivity pointer and finishes the step`() async throws {
        let api = RecordingTransport()
        let router = Router()
        router.onAction("open_ticket_form") { context, payload in
            try await context.ack()
            // Slack sends no trigger_id for the button of a step.
            #expect(payload.triggerId == nil)
            _ = try await context.client.viewsOpen(body: .json(.init(
                triggerId: payload.triggerId ?? payload.interactivity?.interactivityPointer,
                view: .modal(.init(title: "New ticket", blocks: [])),
            )))
            try await context.function(CreateTicket.self).complete(.init(ticketId: "T-3"))
        }

        let response = try await deliverInteraction(stepButtonClick, to: makeTestClient(router, api))

        #expect(response.status == .ok)
        let calls = await api.calls
        #expect(calls.map(\.operation) == ["viewsOpen", "functionsCompleteSuccess"])
        #expect(calls.map(\.authorization) == [["Bearer xwfp-button"], ["Bearer xwfp-button"]])
        #expect(calls.first?.form["trigger_id"] == "111.222.333")
        #expect(calls.last?.form["function_execution_id"] == "Fx3")
    }
    #endif

    @Test(.timeLimit(.minutes(1)))
    func `overlapping requests on one client each use their own token`() async throws {
        let api = RecordingTransport()
        let allRunning = Barrier(count: 3)
        let router = Router()
        router.onFunction(CreateTicket.self) { context, _ in
            await allRunning.wait()
            try await context.say(text: context.executionId, channel: "C1")
            return .complete(.init(ticketId: context.executionId))
        }
        router.onViewSubmission("ticket_form") { context, _ in
            await allRunning.wait()
            try await context.ack()
            try await context.say(text: "app", channel: "C1")
        }

        try await run(router, slack: makeSlack(api)) { handle in
            let client = HTTPTestClient(runningApp: handle)
            async let first: Void = deliverStep(to: client, executionId: "FxA", token: "xwfp-a")
            async let second: Void = deliverStep(to: client, executionId: "FxB", token: "xwfp-b")
            async let ordinary = deliverSubmission(to: client, step: nil)
            _ = try await (first, second, ordinary)
        }

        let calls = await api.calls
        #expect(calls.count == 5)
        for call in calls {
            let expected = switch call.form["text"] ?? call.form["function_execution_id"] {
            case "FxA": "Bearer xwfp-a"
            case "FxB": "Bearer xwfp-b"
            default: "Bearer xoxb-app"
            }
            #expect(call.authorization == [expected])
        }
    }

    @Test(arguments: ["other_step", nil])
    func `a request from another step or none cannot finish the step`(step: String?) async throws {
        let api = RecordingTransport()
        let router = Router()
        router.onViewSubmission("ticket_form") { context, _ in
            try await context.ack()
            #expect(throws: Slack.Error.self) { try context.function(CreateTicket.self) }
        }

        _ = try await deliverSubmission(to: router, api: api, step: step)

        #expect(await api.calls.isEmpty)
    }
}

private enum CreateTicket: SlackFunction {
    static let callbackId = "create_ticket"

    struct Inputs: Decodable, Equatable {
        let title: String
        let amount: Int?
    }

    struct Outputs: Encodable {
        let ticketId: String

        enum CodingKeys: String, CodingKey {
            case ticketId = "ticket_id"
        }
    }
}

private actor Recorder<Value: Sendable> {
    private(set) var values: [Value] = []

    func append(_ value: Value) {
        values.append(value)
    }
}

/// Holds its callers until `count` of them have arrived.
private actor Barrier {
    private var remaining: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(count: Int) {
        remaining = count
    }

    func wait() async {
        remaining -= 1
        guard remaining > 0 else {
            waiting.forEach { $0.resume() }
            waiting = []
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }
}

private actor RecordingTransport: ClientTransport {
    struct Call {
        let operation: String
        let authorization: [String]
        let form: [String: String]
    }

    private(set) var calls: [Call] = []
    private let response: String

    init(response: String = #"{"ok": true}"#) {
        self.response = response
    }

    func send(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL _: URL,
        operationID: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var components = URLComponents()
        if let body {
            components.percentEncodedQuery = try await String(collecting: body, upTo: 1 << 20)
        }
        calls.append(Call(
            operation: operationID,
            authorization: request.headerFields[values: .authorization],
            form: Dictionary((components.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 },
        ))
        return (HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]), HTTPBody(response))
    }
}

extension Collection {
    fileprivate var only: Element? {
        count == 1 ? first : nil
    }
}

private func makeTestClient(_ router: Router, _ api: RecordingTransport) -> HTTPTestClient {
    HTTPTestClient(waitingForHandlersOf: makeSlack(api), router: router)
}

private func makeSlack(_ api: RecordingTransport) -> Slack {
    Slack(transport: api, configuration: .init(token: "xoxb-app", signingSecret: "secret"))
}

private func deliver(_ body: String, contentType: String, to handler: HTTPTestClient) async throws -> HTTPResponse {
    let (request, body) = signedRequest(
        secret: "secret",
        method: .post,
        path: "/slack/events",
        contentType: contentType,
        body: Data(body.utf8),
        timestamp: currentTimestamp(),
    )
    return try await handler.handle(request, body: body).response
}

private func deliverStep(
    to router: Router,
    api: RecordingTransport,
    callbackId: String = "create_ticket",
    inputs: String = #"{"title": "hey", "amount": 2}"#,
    parameters: String = "[]",
    token: String? = "xwfp-step",
) async throws {
    try await deliverStep(
        to: makeTestClient(router, api),
        callbackId: callbackId,
        inputs: inputs,
        parameters: parameters,
        token: token,
    )
}

private func deliverStep(
    to handler: HTTPTestClient,
    callbackId: String = "create_ticket",
    inputs: String = #"{"title": "hey", "amount": 2}"#,
    parameters: String = "[]",
    executionId: String = "Fx1",
    token: String?,
) async throws {
    let tokenField = token.map { #", "bot_access_token": "\#($0)""# } ?? ""
    let response = try await deliver("""
    {
      "team_id": "T123", "api_app_id": "A123", "type": "event_callback", "event_id": "Ev123", "event_time": 123,
      "event": {
        "type": "function_executed",
        "function": { "id": "Fn1", "callback_id": "\(callbackId)", "input_parameters": \(parameters) },
        "inputs": \(inputs),
        "function_execution_id": "\(executionId)"\(tokenField)
      }
    }
    """, contentType: "application/json", to: handler)
    #expect(response.status == .ok)
}

private func deliverSubmission(to router: Router, api: RecordingTransport, step: String?) async throws -> HTTPResponse {
    try await deliverSubmission(to: makeTestClient(router, api), step: step)
}

private func deliverSubmission(to handler: HTTPTestClient, step: String?) async throws -> HTTPResponse {
    let stepFields = step.map {
        #""function_data": { "execution_id": "Fx2", "function": { "callback_id": "\#($0)" } }, "bot_access_token": "xwfp-view","#
    } ?? ""
    return try await deliverInteraction("""
    {
      "type": "view_submission", \(stepFields)
      "user": { "id": "U123" }, "team": { "id": "T123", "domain": "example" }, "api_app_id": "A123",
      "view": {
        "id": "V123", "team_id": "T123", "type": "modal", "callback_id": "ticket_form",
        "title": { "type": "plain_text", "text": "Test" }, "blocks": [], "state": { "values": {} }
      }
    }
    """, to: handler)
}

private func deliverInteraction(_ json: String, to handler: HTTPTestClient) async throws -> HTTPResponse {
    let payload = try #require(json.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
    return try await deliver("payload=\(payload)", contentType: "application/x-www-form-urlencoded", to: handler)
}

/// Follows the `block_actions` payload in java-slack-sdk's `RemoteFunctionTest`, which has an interactivity pointer
/// and no `trigger_id` or `response_url`.
private let stepButtonClick = """
{
  "type": "block_actions",
  "team": { "id": "T123", "domain": "example" },
  "user": { "id": "U123", "name": "user", "team_id": "T123" },
  "channel": { "id": "D123", "name": "directmessage" },
  "message": {
    "bot_id": "B123", "type": "message", "text": "hey!", "user": "U456", "ts": "1700615389.639759", "app_id": "A123",
    "blocks": [{
      "type": "actions", "block_id": "b",
      "elements": [{
        "type": "button", "action_id": "open_ticket_form", "value": "clicked",
        "text": { "type": "plain_text", "text": "Add details", "emoji": true }
      }]
    }],
    "team": "T123"
  },
  "container": { "type": "message", "message_ts": "1700615389.639759", "channel_id": "D123", "is_ephemeral": false },
  "actions": [{
    "block_id": "b", "action_id": "open_ticket_form", "type": "button", "value": "clicked",
    "text": { "type": "plain_text", "text": "Add details", "emoji": true }, "action_ts": "1700615393.797628"
  }],
  "api_app_id": "A123",
  "state": { "values": {} },
  "bot_access_token": "xwfp-button",
  "function_data": {
    "execution_id": "Fx3", "function": { "callback_id": "create_ticket" }, "inputs": { "title": "hey", "amount": 1 }
  },
  "interactivity": {
    "interactor": { "secret": "secret", "id": "U123" }, "interactivity_pointer": "111.222.333"
  }
}
"""
#endif
