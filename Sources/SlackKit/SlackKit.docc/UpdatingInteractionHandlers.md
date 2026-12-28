# Updating Interaction Handlers

Replace the router and acknowledgement APIs that 2027.1.0 removed.

## Overview

2027.1.0 removes APIs that 2026.x deprecated and makes `team` optional for block actions, block suggestions, global and message shortcuts, view submissions and view closures. Each removed API has a deprecation warning in 2026.x that names its replacement, so building with the latest 2026.x release first shows where you use them.

Three changes have no compiler error:

- In Socket Mode, acknowledging a request twice now throws. See <doc:UpdatingInteractionHandlers#Acknowledge-each-request-once>.
- In HTTP mode, Slack gets its response before the handler finishes. See <doc:UpdatingInteractionHandlers#Check-what-relies-on-the-HTTP-response>.
- Socket Mode runs up to 64 handlers at a time. See <doc:UpdatingInteractionHandlers#Check-how-many-Socket-Mode-handlers-run-at-a-time>.

## Match actions by action_id

`Router.onBlockAction(_:handler:)` matched the containing view's `callback_id` instead of the element's `action_id`, unlike Bolt, so it never matched elements in messages. Register `onAction(_:blockId:handler:)` for each element instead:

```swift
// Before
router.onBlockAction("approval_modal") { context, payload in ... }

// After
router.onAction("approve") { context, payload in
    try await context.ack()
}
```

To handle every action in a view, use `onInteractive(_:)` and check the payload's `callbackId`.

## Read the interacted elements from blockActions

`BlockActionsPayload.actions` decoded the interacted elements as Block Kit element definitions, without their selected values. Read `blockActions`, which has each action's `actionId`, `blockId` and selected values:

```swift
// Before
let element = payload.actions.first

// After
let value = payload.blockActions.first?.value
```

## Clear a modal stack without a view

`Ack.ResponseAction.clear` is gone, so `ack(responseAction: .clear, view:)` no longer compiles. Slack documents `clear` without a view; call `ack(responseAction: .clear)`.

## Use the corrected names

The misspelled `BlockActionsPaylaod` typealias and `Router.onGlboalShortcut(_:handler:)` are removed. Use `BlockActionsPayload` and `onGlobalShortcut(_:handler:)`.

## Acknowledge each request once

In Socket Mode, a second `ack` for the same request now throws `Slack.Error` and sends nothing, as it already did in HTTP mode. In 2026.x, Socket Mode sent both. Code after the second call no longer runs, and if `recoverFromAppError` is `false` the error ends `SlackApp.run()`.

Choose the response before acknowledging, and return after an early one:

```swift
// Before
router.onViewSubmission("signup") { context, payload in
    try await context.ack()
    if let errors = validate(payload) {
        try await context.ack(errors: errors)
    }
}

// After
router.onViewSubmission("signup") { context, payload in
    if let errors = validate(payload) {
        try await context.ack(errors: errors)
        return
    }
    try await context.ack()
}
```

## Configure Socket Mode by name

`SocketModeConfiguration` replaces the `SocketModeOptions` flags, and the `configuration` label replaces `options`. Both flags are now properties, and still on by default. Turn one off instead of listing the others:

```swift
// Before
mode: .socketMode(options: [.autoReconnectWhenDisconnected])

// After
mode: .socketMode(configuration: .init(recoverFromAppError: false))
```

`options: [.recoverFromAppError]` becomes `configuration: .init(autoReconnectWhenDisconnected: false)`, and `options: []` becomes `configuration: .init(autoReconnectWhenDisconnected: false, recoverFromAppError: false)`. Calls without `options` don't change.

Code that reads the values of a mode needs new patterns: `case let .socketMode(configuration, logger)`, and `case let .http(adapter, _, _)` instead of `case let .http(adapter)`.

## Check how many Socket Mode handlers run at a time

In 2026.x, Socket Mode ran any number of handlers at a time. It now runs up to 64. While all of them are busy, interactions and slash commands are not acknowledged, so Slack shows the user an error, and up to 64 events wait in memory. If your handlers run for a long time, raise the limit:

```swift
mode: .socketMode(configuration: .init(maxConcurrentHandlers: 200))
```

## Check what relies on the HTTP response

In 2026.x, HTTP mode responded to Slack after the handler finished, even if it called `ack()` first. The response is now ready right away for an event, and when the handler calls `ack()` for a slash command or interaction. The handler continues in a task that belongs to the app, so slow work in an event handler or after `ack()` no longer delays the response. Commands and interactions still have to call `ack()` within three seconds. Most apps need no changes. Check yours if:

- It runs on a platform that suspends the process once it has responded, such as AWS Lambda. Handlers may not finish there, so pass `configuration: .init(processBeforeResponse: true)` to `.http` to respond after the handler finishes.
- Its handlers read task-local values that the server sets for each request. They no longer reach handlers.
- It limits open requests to limit how many handlers run. Limit the work itself instead.
- It has its own `HTTPServerAdapter`. `run(handler:)` has to return only when the server stops: the app then answers later events, interactions and slash commands with a `503`.

An event that was answered is lost if the process ends before its handler finishes, because Slack does not deliver it again. `SlackApp.run()` waits for running handlers after the server stops, so shut the app down gracefully.

## Unwrap the workspace for an interaction

For apps installed on an Enterprise organization, Slack can send `team: null`. The `team` property is now optional on `BlockActionsPayload`, `BlockSuggestionPayload`, `GlobalShortcutPayload`, `MessageShortcutPayload`, `ViewSubmissionPayload` and `ViewClosedPayload`. Use optional chaining or unwrap the team where you need workspace information.

```swift
let teamId = payload.team?.id
```
