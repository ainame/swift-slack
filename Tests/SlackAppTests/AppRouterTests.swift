#if Events
import Foundation
import HTTPTypes
import Logging
import OpenAPIRuntime
@testable import SlackApp
import SlackClient
import Testing

struct AppRouterTests {
    @Test func `approval button with null team reaches action handler`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onAction("approve") { _, payload in
            #expect(payload.team == nil)
            #expect(payload.user.id == "U123")
            let value = try #require(payload.blockActions.first?.value)
            await tracker.set(value)
        }
        let data = Data("""
        {
          "type": "block_actions",
          "team": null,
          "enterprise": { "id": "E123" },
          "user": { "id": "U123" },
          "container": { "type": "message", "channel_id": "C123", "message_ts": "123.456", "is_ephemeral": false },
          "actions": [{ "type": "button", "action_id": "approve", "block_id": "approval", "value": "request-123" }]
        }
        """.utf8)
        let envelope = try JSONDecoder().decode(InteractiveEnvelope.self, from: data)

        #expect(try await dispatch(router, envelope))
        #expect(await tracker.value == "request-123")
    }

    @Test func `slash command registration uses last handler`() async throws {
        actor Tracker {
            private(set) var value: String?
            func set(_ value: String) {
                self.value = value
            }
        }

        let tracker = Tracker()
        let router = Router()
        router.onSlashCommand("/test") { _, _ in await tracker.set("first") }
        router.onSlashCommand("/test") { _, _ in await tracker.set("second") }

        let fixedRouter = Router.FixedRouter(from: router)
        try await fixedRouter.dispatch(
            context: .request(makeRequestContext()),
            request: .slashCommand(makeSlashCommandPayload(command: "/test")),
        )

        #expect(await tracker.value == "second")
    }

    @Test func `specific event dispatch uses last typed handler`() async throws {
        actor Tracker {
            private(set) var text: String?
            func setText(_ value: String?) {
                text = value
            }
        }

        let tracker = Tracker()
        let router = Router()
        router.onEvent(MessageEvent.self) { _, _, _ in
            await tracker.setText("first")
        }
        router.onEvent(MessageEvent.self) { _, _, event in
            await tracker.setText(event.text)
        }

        let envelope = try makeMessageEventEnvelope(text: "hello")
        let fixedRouter = Router.FixedRouter(from: router)
        try await fixedRouter.dispatch(
            context: .event(makeEventContext()),
            request: .event(envelope),
        )

        #expect(await tracker.text == "hello")
    }

    @Test(arguments: [
        (AppDeletedEvent.self, "app_deleted"),
        (AppInstalledEvent.self, "app_installed"),
        (AppUninstalledTeamEvent.self, "app_uninstalled_team"),
        (AssistantThreadContextChangedEvent.self, "assistant_thread_context_changed"),
        (AssistantThreadStartedEvent.self, "assistant_thread_started"),
        (EntityDetailsRequestedEvent.self, "entity_details_requested"),
        (MessageMetadataDeletedEvent.self, "message_metadata_deleted"),
        (MessageMetadataPostedEvent.self, "message_metadata_posted"),
        (MessageMetadataUpdatedEvent.self, "message_metadata_updated"),
        (SharedChannelInviteAcceptedEvent.self, "shared_channel_invite_accepted"),
        (SharedChannelInviteApprovedEvent.self, "shared_channel_invite_approved"),
        (SharedChannelInviteDeclinedEvent.self, "shared_channel_invite_declined"),
        (SharedChannelInviteReceivedEvent.self, "shared_channel_invite_received"),
    ] as [(any SlackEvent.Type, String)])
    func `event reaches the handler of its own type`(eventType: any SlackEvent.Type, name: String) async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onEvent { _, _ in await tracker.set("broad") }
        func register(_ type: (some SlackEvent).Type) {
            router.onEvent(type) { _, _, event in await tracker.set(event._type) }
        }
        register(eventType)

        let json = """
        {
          "team_id": "T123",
          "api_app_id": "A123",
          "event": {"type": "\(name)"},
          "type": "event_callback",
          "event_id": "Ev123",
          "event_time": 123
        }
        """
        let envelope = try JSONDecoder().decode(EventsApiEnvelope<Event>.self, from: Data(json.utf8))
        try await Router.FixedRouter(from: router).dispatch(
            context: .event(makeEventContext()),
            request: .event(envelope),
        )

        #expect(await tracker.value == name)
    }

    @Test func `broad event dispatch uses last handler`() async throws {
        actor Tracker {
            private(set) var value: String?
            func set(_ value: String) {
                self.value = value
            }
        }

        let tracker = Tracker()
        let router = Router()
        router.onEvent { _, _ in await tracker.set("first") }
        router.onEvent { _, _ in await tracker.set("second") }

        let envelope = try makeMessageEventEnvelope(text: "hello")
        let fixedRouter = Router.FixedRouter(from: router)
        try await fixedRouter.dispatch(
            context: .event(makeEventContext()),
            request: .event(envelope),
        )

        #expect(await tracker.value == "second")
    }

    @Test func `typed event takes precedence over broad event handler`() async throws {
        actor Tracker {
            private(set) var value: String?
            func set(_ value: String) {
                self.value = value
            }
        }

        let tracker = Tracker()
        let router = Router()
        router.onEvent { _, _ in await tracker.set("broad") }
        router.onEvent(MessageEvent.self) { _, _, _ in await tracker.set("typed") }

        let envelope = try makeMessageEventEnvelope(text: "hello")
        let fixedRouter = Router.FixedRouter(from: router)
        try await fixedRouter.dispatch(
            context: .event(makeEventContext()),
            request: .event(envelope),
        )

        #expect(await tracker.value == "typed")
    }

    @Test func `interactive dispatch uses specific handler over broad interactive handler`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onInteractive { _, _ in await tracker.set("broad") }
        router.onAction("button-id") { _, _ in await tracker.set("action") }

        try await dispatch(router, makeBlockActionEnvelope(actionId: "button-id", viewCallbackId: "modal"))

        #expect(await tracker.value == "action")
    }

    @Test func `action dispatch matches action id from message without view`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onInteractive { _, _ in await tracker.set("broad") }
        router.onAction("button-id") { _, payload in
            await tracker.set(payload.blockActions.first?.actionId ?? "")
        }

        try await dispatch(router, makeBlockActionEnvelope(actionId: "button-id", viewCallbackId: nil))

        #expect(await tracker.value == "button-id")
    }

    @Test func `action dispatch ignores other action ids`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onInteractive { _, _ in await tracker.set("broad") }
        router.onAction("other-id") { _, _ in await tracker.set("action") }

        try await dispatch(router, makeBlockActionEnvelope(actionId: "button-id", viewCallbackId: nil))

        #expect(await tracker.value == "broad")
    }

    @Test func `action dispatch prefers handler with matching block id`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onAction("button-id") { _, _ in await tracker.set("action") }
        router.onAction("button-id", blockId: "block-1") { _, _ in await tracker.set("block-1") }
        router.onAction("button-id", blockId: "block-2") { _, _ in await tracker.set("block-2") }

        try await dispatch(router, makeBlockActionEnvelope(actionId: "button-id", blockId: "block-1", viewCallbackId: nil))
        #expect(await tracker.value == "block-1")

        try await dispatch(router, makeBlockActionEnvelope(actionId: "button-id", blockId: "block-3", viewCallbackId: nil))
        #expect(await tracker.value == "action")
    }

    @Test func `action dispatch prefers block id match across all actions`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onAction("first") { _, _ in await tracker.set("first") }
        router.onAction("second", blockId: "block-2") { _, _ in await tracker.set("second") }

        try await dispatch(router, makeBlockActionEnvelope(actions: [
            (actionId: "first", blockId: "block-1"),
            (actionId: "second", blockId: "block-2"),
        ]))

        #expect(await tracker.value == "second")
    }

    @Test func `action dispatch with block id ignores other blocks`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onInteractive { _, _ in await tracker.set("broad") }
        router.onAction("button-id", blockId: "block-2") { _, _ in await tracker.set("block-2") }

        try await dispatch(router, makeBlockActionEnvelope(actionId: "button-id", blockId: "block-1", viewCallbackId: nil))

        #expect(await tracker.value == "broad")
    }

    @Test func `interactive dispatch uses last broad handler`() async throws {
        actor Tracker {
            private(set) var value: String?
            func set(_ value: String) {
                self.value = value
            }
        }

        let tracker = Tracker()
        let router = Router()
        router.onInteractive { _, _ in await tracker.set("first") }
        router.onInteractive { _, _ in await tracker.set("second") }

        let body = try makeBlockActionEnvelope(actionId: "button-id", viewCallbackId: nil)
        let fixedRouter = Router.FixedRouter(from: router)
        try await fixedRouter.dispatch(context: .request(makeRequestContext()), request: .interactive(body))

        #expect(await tracker.value == "second")
    }

    #if SocketMode
    @Test(arguments: [#""team":null,"#, ""])
    func `org-installed view closure reaches its handler over Socket Mode without a workspace`(teamField: String) async throws {
        let data = Data("""
        {
          "type": "interactive", "envelope_id": "env-1", "accepts_response_payload": true,
          "payload": {
            "type": "view_closed", "user": {"id": "U123"}, "is_cleared": false,
            "enterprise": {"id": "E123"}, \(teamField)
            "view": {"type": "modal", "callback_id": "modal", "title": {"type": "plain_text", "text": "Test"}, "blocks": []}
          }
        }
        """.utf8)
        let envelope = try JSONDecoder().decode(SocketModeMessageEnvelope.self, from: data)
        guard case let .interactive(interaction) = envelope.payload else {
            Issue.record("Expected an interactive envelope")
            return
        }
        let router = Router()
        router.onViewClosed("modal") { _, payload in
            #expect(payload.team == nil)
            #expect(payload.enterprise?.id == "E123")
        }
        #expect(try await dispatch(router, interaction))
    }
    #endif

    @Test(arguments: [false, true])
    func `view submission and closed handlers for one callback id both run`(closedFirst: Bool) async throws {
        let tracker = ValueTracker()
        let router = Router()
        let registerSubmission = {
            router.onViewSubmission("modal") { _, payload in await tracker.set("submission:\(payload._type)") }
        }
        let registerClosed = {
            router.onViewClosed("modal") { _, payload in await tracker.set("closed:\(payload._type)") }
        }
        if closedFirst {
            registerClosed()
            registerSubmission()
        } else {
            registerSubmission()
            registerClosed()
        }

        #expect(try await dispatch(router, makeViewSubmissionEnvelope(callbackId: "modal")))
        #expect(await tracker.value == "submission:view_submission")

        #expect(try await dispatch(router, makeViewClosedEnvelope(callbackId: "modal")))
        #expect(await tracker.value == "closed:view_closed")
    }

    @Test(arguments: [false, true])
    func `onView is a fallback for view payload types without a specific handler`(viewFirst: Bool) async throws {
        let tracker = ValueTracker()
        let router = Router()
        let registerView = {
            router.onView("modal") { _, payload in await tracker.set("view:\(payload._type)") }
        }
        if viewFirst {
            registerView()
        }
        router.onViewSubmission("modal") { _, _ in await tracker.set("submission") }
        if !viewFirst {
            registerView()
        }

        #expect(try await dispatch(router, makeViewSubmissionEnvelope(callbackId: "modal")))
        #expect(await tracker.value == "submission")

        #expect(try await dispatch(router, makeViewClosedEnvelope(callbackId: "modal")))
        #expect(await tracker.value == "view:view_closed")
    }

    @Test func `specific view handlers take precedence over onView registered later`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onViewSubmission("modal") { _, _ in await tracker.set("submission") }
        router.onViewClosed("modal") { _, _ in await tracker.set("closed") }
        router.onView("modal") { _, _ in await tracker.set("view") }

        #expect(try await dispatch(router, makeViewSubmissionEnvelope(callbackId: "modal")))
        #expect(await tracker.value == "submission")

        #expect(try await dispatch(router, makeViewClosedEnvelope(callbackId: "modal")))
        #expect(await tracker.value == "closed")
    }

    @Test func `onView handles both view payload types`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onView("modal") { _, payload in await tracker.set(payload._type) }

        #expect(try await dispatch(router, makeViewSubmissionEnvelope(callbackId: "modal")))
        #expect(await tracker.value == "view_submission")

        #expect(try await dispatch(router, makeViewClosedEnvelope(callbackId: "modal")))
        #expect(await tracker.value == "view_closed")
    }

    @Test func `view handler registration uses last handler of each kind`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onViewSubmission("modal") { _, _ in await tracker.set("first submission") }
        router.onViewSubmission("modal") { _, _ in await tracker.set("second submission") }
        router.onView("modal") { _, _ in await tracker.set("first view") }
        router.onView("modal") { _, _ in await tracker.set("second view") }

        #expect(try await dispatch(router, makeViewSubmissionEnvelope(callbackId: "modal")))
        #expect(await tracker.value == "second submission")

        #expect(try await dispatch(router, makeViewClosedEnvelope(callbackId: "modal")))
        #expect(await tracker.value == "second view")
    }

    @Test func `view payload without a callback id falls back to onInteractive`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onViewSubmission("modal") { _, _ in await tracker.set("submission") }
        router.onView("modal") { _, _ in await tracker.set("view") }

        #expect(try await !dispatch(router, makeViewSubmissionEnvelope(callbackId: nil)))
        #expect(await tracker.value == nil)

        router.onInteractive { _, _ in await tracker.set("broad") }
        #expect(try await dispatch(router, makeViewSubmissionEnvelope(callbackId: nil)))
        #expect(await tracker.value == "broad")
    }

    @Test func `view payload without a handler for its type is not handled`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onViewClosed("modal") { _, _ in await tracker.set("closed") }
        router.onViewSubmission("other") { _, _ in await tracker.set("other") }

        #expect(try await !dispatch(router, makeViewSubmissionEnvelope(callbackId: "modal")))
        #expect(await tracker.value == nil)
    }

    @Test func `view payload without a handler for its type falls back to onInteractive`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onInteractive { _, _ in await tracker.set("broad") }
        router.onViewSubmission("modal") { _, _ in await tracker.set("submission") }

        #expect(try await dispatch(router, makeViewClosedEnvelope(callbackId: "modal")))
        #expect(await tracker.value == "broad")
    }

    @Test func `global and message shortcuts sharing a callback id reach their own handlers`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onInteractive { _, _ in await tracker.set("broad") }
        router.onGlobalShortcut("translate") { _, payload in
            await tracker.set("global:\(payload._type)")
        }
        router.onMessageShortcut("translate") { _, payload in
            await tracker.set("message:\(payload._type):\(payload.channel.id ?? ""):\(payload.message.text ?? "")")
        }

        #expect(try await dispatch(router, makeGlobalShortcutEnvelope(callbackId: "translate")))
        #expect(await tracker.value == "global:shortcut")

        #expect(try await dispatch(router, makeMessageShortcutEnvelope(callbackId: "translate")))
        #expect(await tracker.value == "message:message_action:C123:hello")
    }

    @Test func `shortcut without a handler for its type and callback id falls back to onInteractive`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onGlobalShortcut("global") { _, _ in await tracker.set("global") }
        router.onMessageShortcut("message") { _, _ in await tracker.set("message") }

        // Each callback ID is registered only for the other type of shortcut.
        let envelopes = try [
            makeGlobalShortcutEnvelope(callbackId: "message"),
            makeMessageShortcutEnvelope(callbackId: "global"),
        ]
        for envelope in envelopes {
            #expect(try await !dispatch(router, envelope))
        }
        #expect(await tracker.value == nil)

        router.onInteractive { _, envelope in await tracker.set("broad:\(envelope.body._type)") }
        #expect(try await dispatch(router, envelopes[0]))
        #expect(await tracker.value == "broad:shortcut")
        #expect(try await dispatch(router, envelopes[1]))
        #expect(await tracker.value == "broad:message_action")
    }

    @Test func `unmatched requests log a warning naming the type and ID`() async throws {
        let cases: [(request: Request, warning: String)] = try [
            (
                .slashCommand(makeSlashCommandPayload(command: "/unknown")),
                #"No handler matched slash command "/unknown""#,
            ),
            (
                .interactive(makeBlockActionEnvelope(actions: [("approve", "request"), ("deny", "request")])),
                #"No handler matched block_actions with action_id "approve" and block_id "request", action_id "deny" and block_id "request""#,
            ),
            (
                .interactive(makeViewSubmissionEnvelope(callbackId: "modal")),
                #"No handler matched view_submission with callback_id "modal""#,
            ),
            (
                .interactive(makeViewSubmissionEnvelope(callbackId: nil)),
                "No handler matched view_submission with no callback_id",
            ),
            (
                .interactive(makeViewClosedEnvelope(callbackId: "modal")),
                #"No handler matched view_closed with callback_id "modal""#,
            ),
        ]

        for (request, warning) in cases {
            let logs = LogRecorder()
            let router = Router()
            router.onSlashCommand("/known") { _, _ in }
            router.onAction("other") { _, _ in }
            router.onViewSubmission("other") { _, _ in }

            let matched = try await Router.FixedRouter(from: router).dispatch(
                context: .request(makeRequestContext(logger: logs.makeLogger())),
                request: request,
            )

            #expect(!matched)
            #expect(await logs.warnings() == [warning])
        }
    }

    @Test func `unmatched event logs a warning naming the event type`() async throws {
        let logs = LogRecorder()
        let router = Router()
        router.onEvent(AppMentionEvent.self) { _, _, _ in }

        let matched = try await Router.FixedRouter(from: router).dispatch(
            context: .event(makeEventContext(logger: logs.makeLogger())),
            request: .event(makeMessageEventEnvelope(text: "hello")),
        )

        #expect(!matched)
        #expect(await logs.warnings() == [#"No handler matched event "message" (MessageEvent)"#])
    }

    @Test func `onUnmatched receives unmatched requests instead of the warning`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onSlashCommand("/known") { _, _ in }
        router.onUnmatched { _, request in
            switch request {
            case let .slashCommand(payload):
                await tracker.set(payload.command)
            case let .interactive(envelope):
                guard case let .blockActions(payload) = envelope.body else { return }
                await tracker.set(payload.blockActions.first?.actionId ?? "")
            case .event:
                await tracker.set("event")
            default:
                await tracker.set("other")
            }
        }
        let fixed = Router.FixedRouter(from: router)

        let logs = LogRecorder()
        let commandMatched = try await fixed.dispatch(
            context: .request(makeRequestContext(logger: logs.makeLogger())),
            request: .slashCommand(makeSlashCommandPayload(command: "/unknown")),
        )
        #expect(!commandMatched)
        #expect(await tracker.value == "/unknown")

        let actionMatched = try await fixed.dispatch(
            context: .request(makeRequestContext(logger: logs.makeLogger())),
            request: .interactive(makeBlockActionEnvelope(actions: [("approve", "request")])),
        )
        #expect(!actionMatched)
        #expect(await tracker.value == "approve")

        let eventMatched = try await fixed.dispatch(
            context: .event(makeEventContext(logger: logs.makeLogger())),
            request: .event(makeMessageEventEnvelope(text: "hello")),
        )
        #expect(!eventMatched)
        #expect(await tracker.value == "event")
        #expect(await logs.warnings().isEmpty)
    }

    @Test func `onUnmatched does not receive requests a catch-all handles`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onInteractive { _, _ in await tracker.set("interactive") }
        router.onEvent { _, _ in await tracker.set("event") }
        router.onUnmatched { _, _ in await tracker.set("unmatched") }
        let fixed = Router.FixedRouter(from: router)

        #expect(try await fixed.dispatch(
            context: .request(makeRequestContext()),
            request: .interactive(makeBlockActionEnvelope(actions: [("approve", "request")])),
        ))
        #expect(await tracker.value == "interactive")

        #expect(try await fixed.dispatch(
            context: .event(makeEventContext()),
            request: .event(makeMessageEventEnvelope(text: "hello")),
        ))
        #expect(await tracker.value == "event")
    }

    @Test func `onUnmatched errors go to onError`() async throws {
        struct Failure: Error {}
        let tracker = ValueTracker()
        let router = Router()
        router.onUnmatched { _, _ in throw Failure() }
        router.onError { _, _, error in await tracker.set(String(describing: type(of: error))) }

        await #expect(throws: Failure.self) {
            try await Router.FixedRouter(from: router).dispatch(
                context: .request(makeRequestContext()),
                request: .slashCommand(makeSlashCommandPayload(command: "/unknown")),
            )
        }
        #expect(await tracker.value == "Failure")
    }

    @Test func `requests handled by a fallback handler do not log a warning`() async throws {
        let logs = LogRecorder()
        let router = Router()
        router.onInteractive { _, _ in }

        let matched = try await Router.FixedRouter(from: router).dispatch(
            context: .request(makeRequestContext(logger: logs.makeLogger())),
            request: .interactive(makeBlockActionEnvelope(actionId: "button", viewCallbackId: nil)),
        )

        #expect(matched)
        #expect(await logs.warnings().isEmpty)
    }

    @Test func `block suggestion dispatches by action id`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onBlockSuggestion("assignee") { _, payload in await tracker.set(payload.value) }
        router.onBlockSuggestion("other") { _, _ in await tracker.set("other") }

        #expect(try await dispatch(router, makeBlockSuggestionEnvelope(actionId: "assignee", blockId: "people", value: "ann")))
        #expect(await tracker.value == "ann")
    }

    @Test func `block suggestion handler with block id takes precedence regardless of registration order`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onBlockSuggestion("assignee", blockId: "people") { _, _ in await tracker.set("block") }
        router.onBlockSuggestion("assignee") { _, _ in await tracker.set("action") }

        #expect(try await dispatch(router, makeBlockSuggestionEnvelope(actionId: "assignee", blockId: "people")))
        #expect(await tracker.value == "block")

        #expect(try await dispatch(router, makeBlockSuggestionEnvelope(actionId: "assignee", blockId: "other")))
        #expect(await tracker.value == "action")
    }

    @Test func `block suggestion without a matching handler goes to onInteractive`() async throws {
        let tracker = ValueTracker()
        let router = Router()
        router.onInteractive { _, envelope in await tracker.set(envelope._type) }
        router.onBlockSuggestion("assignee", blockId: "people") { _, _ in await tracker.set("block") }
        // onAction matches block_actions only, even for the same action_id.
        router.onAction("location") { _, _ in await tracker.set("action") }

        #expect(try await dispatch(router, makeBlockSuggestionEnvelope(actionId: "location", blockId: "people")))
        #expect(await tracker.value == "block_suggestion")
    }

    @Test func `unmatched block suggestion logs a warning naming its IDs`() async throws {
        let logs = LogRecorder()
        let router = Router()
        router.onBlockSuggestion("other") { _, _ in }

        let matched = try await Router.FixedRouter(from: router).dispatch(
            context: .request(makeRequestContext(logger: logs.makeLogger())),
            request: .interactive(makeBlockSuggestionEnvelope(actionId: "assignee", blockId: "people")),
        )

        #expect(!matched)
        #expect(await logs.warnings() == [#"No handler matched block_suggestion with action_id "assignee" and block_id "people""#])
    }
}

private func makeBlockSuggestionEnvelope(
    actionId: String,
    blockId: String,
    value: String = "",
) throws -> InteractiveEnvelope {
    let json = """
    {
      "type": "block_suggestion",
      "user": { "id": "U123" },
      "team": { "id": "T123", "domain": "example" },
      "api_app_id": "A123",
      "container": { "type": "message", "message_ts": "123.456", "channel_id": "C123", "is_ephemeral": false },
      "action_id": "\(actionId)",
      "block_id": "\(blockId)",
      "value": "\(value)"
    }
    """
    return try JSONDecoder().decode(InteractiveEnvelope.self, from: Data(json.utf8))
}

private func makeSlashCommandPayload(command: String) throws -> SlashCommandsPayload {
    let bodyData = try #require(
        """
        {
          "trigger_id": "trigger",
          "command": "\(command)",
          "text": "",
          "user_id": "U123",
          "user_name": "ainame",
          "team_id": "T123",
          "team_domain": "example",
          "channel_id": "C123",
          "channel_name": "general",
          "response_url": "https://hooks.slack.com/commands/T123/1/2",
          "api_app_id": "A123",
          "token": "legacy"
        }
        """.data(using: .utf8),
    )
    return try JSONDecoder().decode(SlashCommandsPayload.self, from: bodyData)
}

private func makeMessageEventEnvelope(text: String) throws -> EventsApiEnvelope<Event> {
    let eventData = try #require(
        """
        {
          "team_id": "T123",
          "api_app_id": "A123",
          "event": {
            "type": "message",
            "channel": "C123",
            "channel_type": "channel",
            "event_ts": "123",
            "team": "T123",
            "text": "\(text)",
            "ts": "123",
            "user": "U123"
          },
          "type": "event_callback",
          "event_id": "Ev123",
          "event_time": 123
        }
        """.data(using: .utf8),
    )
    return try JSONDecoder().decode(EventsApiEnvelope<Event>.self, from: eventData)
}

private actor ValueTracker {
    private(set) var value: String?
    func set(_ value: String) {
        self.value = value
    }
}

@discardableResult
private func dispatch(_ router: Router, _ envelope: InteractiveEnvelope) async throws -> Bool {
    let fixedRouter = Router.FixedRouter(from: router)
    return try await fixedRouter.dispatch(context: .request(makeRequestContext()), request: .interactive(envelope))
}

private func makeBlockActionEnvelope(
    actionId: String,
    blockId: String = "block-1",
    viewCallbackId: String?,
) throws -> InteractiveEnvelope {
    try makeBlockActionEnvelope(actions: [(actionId: actionId, blockId: blockId)], viewCallbackId: viewCallbackId)
}

private func makeBlockActionEnvelope(
    actions: [(actionId: String, blockId: String)],
    viewCallbackId: String? = nil,
) throws -> InteractiveEnvelope {
    let container = if viewCallbackId == nil {
        """
        { "type": "message", "message_ts": "123.456", "channel_id": "C123", "is_ephemeral": false }
        """
    } else {
        """
        { "type": "view", "view_id": "V123" }
        """
    }
    let view = viewCallbackId.map {
        """
        "view": {
          "type": "modal",
          "callback_id": "\($0)",
          "title": { "type": "plain_text", "text": "Test" },
          "blocks": []
        },
        """
    } ?? ""
    let actionsJSON = actions.map { action in
        """
        {
          "action_id": "\(action.actionId)",
          "block_id": "\(action.blockId)",
          "text": { "type": "plain_text", "text": "Click" },
          "value": "test",
          "type": "button",
          "action_ts": "123.456"
        }
        """
    }.joined(separator: ",")
    let bodyData = try #require(
        """
        {
          "type": "block_actions",
          "user": { "id": "U123" },
          "api_app_id": "A123",
          "token": "legacy-token",
          "container": \(container),
          "trigger_id": "13345224609.738474920.8088930838d88f008e0",
          "team": { "id": "T123", "domain": "example" },
          "channel": { "id": "C123", "name": "general" },
          \(view)
          "response_url": "https://hooks.slack.com/actions/T123/1/2",
          "actions": [\(actionsJSON)],
          "state": {"values": {}}
        }
        """.data(using: .utf8),
    )
    return try JSONDecoder().decode(InteractiveEnvelope.self, from: bodyData)
}

private func makeGlobalShortcutEnvelope(callbackId: String) throws -> InteractiveEnvelope {
    let json = """
    {
      "type": "shortcut",
      "callback_id": "\(callbackId)",
      "trigger_id": "13345224609.738474920.8088930838d88f008e0",
      "user": { "id": "U123" },
      "team": { "id": "T123", "domain": "example" }
    }
    """
    return try JSONDecoder().decode(InteractiveEnvelope.self, from: Data(json.utf8))
}

private func makeMessageShortcutEnvelope(callbackId: String) throws -> InteractiveEnvelope {
    let json = """
    {
      "type": "message_action",
      "callback_id": "\(callbackId)",
      "trigger_id": "13345224609.738474920.8088930838d88f008e0",
      "response_url": "https://hooks.slack.com/app/T123/456/abc",
      "user": { "id": "U123" },
      "team": { "id": "T123", "domain": "example" },
      "channel": { "id": "C123", "name": "general" },
      "message": { "type": "message", "user": "U456", "ts": "1234567890.123456", "text": "hello" }
    }
    """
    return try JSONDecoder().decode(InteractiveEnvelope.self, from: Data(json.utf8))
}

private func makeViewSubmissionEnvelope(callbackId: String?) throws -> InteractiveEnvelope {
    let callbackIdJSON = callbackId.map { "\"callback_id\": \"\($0)\"," } ?? ""
    let bodyData = try #require(
        """
        {
          "type": "view_submission",
          "user": { "id": "U123" },
          "api_app_id": "A123",
          "token": "legacy-token",
          "trigger_id": "13345224609.738474920.8088930838d88f008e0",
          "team": { "id": "T123", "domain": "example" },
          "view": {
            "id": "V123",
            "team_id": "T123",
            "type": "modal",
            \(callbackIdJSON)
            "title": { "type": "plain_text", "text": "Test" },
            "blocks": [],
            "state": {"values": {}}
          }
        }
        """.data(using: .utf8),
    )
    return try JSONDecoder().decode(InteractiveEnvelope.self, from: bodyData)
}

private func makeViewClosedEnvelope(callbackId: String) throws -> InteractiveEnvelope {
    let bodyData = try #require(
        """
        {
          "type": "view_closed",
          "user": { "id": "U123" },
          "api_app_id": "A123",
          "token": "legacy-token",
          "team": { "id": "T123", "domain": "example" },
          "is_cleared": false,
          "view": {
            "id": "V123",
            "team_id": "T123",
            "type": "modal",
            "callback_id": "\(callbackId)",
            "notify_on_close": true,
            "title": { "type": "plain_text", "text": "Test" },
            "blocks": [],
            "state": {"values": {}}
          }
        }
        """.data(using: .utf8),
    )
    return try JSONDecoder().decode(InteractiveEnvelope.self, from: bodyData)
}

private func makeEventContext(logger: Logger = Logger(label: "test")) async -> SlackApp.EventContext {
    let transport = MockTransport()
    let slack = Slack(transport: transport)
    let client = await slack.client

    return SlackApp.EventContext(
        client: client,
        logger: logger,
        respond: Respond(transport: transport, logger: logger),
        say: Say(client: client, logger: logger),
    )
}

private func makeRequestContext(logger: Logger = Logger(label: "test")) async -> SlackApp.Context {
    let transport = MockTransport()
    let slack = Slack(transport: transport)
    let client = await slack.client

    return SlackApp.Context(
        client: client,
        logger: logger,
        respond: Respond(transport: transport, logger: logger),
        say: Say(client: client, logger: logger),
        ack: Ack(
            basicHandler: {},
            viewHandler: { _, _ in },
            errorHandler: { _ in },
            optionsHandler: { _ in },
        ),
    )
}

#endif
