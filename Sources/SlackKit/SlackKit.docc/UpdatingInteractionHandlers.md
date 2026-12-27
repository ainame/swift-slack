# Updating Interaction Handlers

Replace the router and acknowledgement APIs that 2027.1.0 removed.

## Overview

2027.1.0 removes APIs that 2026.x deprecated and makes `team` optional for block actions, block suggestions, global and message shortcuts, view submissions and view closures. Each removed API has a deprecation warning in 2026.x that names its replacement, so building with the latest 2026.x release first shows every place to change.

Two changes have no compiler error:

- In Socket Mode, acknowledging a request twice now throws. See <doc:UpdatingInteractionHandlers#Acknowledge-each-request-once>.
- In HTTP mode, Slack gets its response before the handler finishes. See <doc:UpdatingInteractionHandlers#Check-what-relies-on-the-HTTP-response>.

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

In Socket Mode, a second `ack` for the same request now throws `Slack.Error` and sends nothing, as it already did in HTTP mode. In 2026.x, Socket Mode sent both. Code after the second call no longer runs, and without `.recoverFromAppError` the error ends `SlackApp.run()`.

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

## Check what relies on the HTTP response

In 2026.x, HTTP mode responded to Slack after the handler finished, even if it called `ack()` first. The response is now ready right away for an event, and when the handler calls `ack()` for a slash command or interaction. The handler continues in a task that belongs to the app, so slow work in an event handler or after `ack()` no longer delays the response. Commands and interactions still have to call `ack()` within three seconds. Most apps need no changes. Check yours if:

- It runs on a platform that suspends the process once it has responded, such as AWS Lambda. Handlers may not finish there, so pass `processBeforeResponse: true` to `.http` to respond after the handler finishes.
- Its handlers read task-local values that the server sets for each request. They no longer reach handlers.
- It limits open requests to limit how many handlers run. Limit the work itself instead.
- It has its own `HTTPServerAdapter`. `run(handler:)` has to return only when the server stops: the app then answers later events, interactions and slash commands with a `503`.

An event that was answered is lost if the process ends before its handler finishes, because Slack does not deliver it again. `SlackApp.run()` waits for running handlers after the server stops, so shut the app down gracefully.

## Unwrap the workspace for an interaction

For apps installed on an Enterprise organization, Slack can send `team: null`. The `team` property is now optional on `BlockActionsPayload`, `BlockSuggestionPayload`, `GlobalShortcutPayload`, `MessageShortcutPayload`, `ViewSubmissionPayload` and `ViewClosedPayload`. Use optional chaining or unwrap the team where you need workspace information.

```swift
let teamId = payload.team?.id
```
