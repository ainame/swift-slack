# Updating Interaction Handlers

Replace the router and acknowledgement APIs that 2027.1.0 removed.

## Overview

2027.1.0 removes APIs that 2026.x deprecated and makes `team` optional for block actions, block suggestions, global and message shortcuts, view submissions and view closures. Each removed API has a deprecation warning in 2026.x that names its replacement, so building with the latest 2026.x release first shows every place to change.

One change has no compiler error: in Socket Mode, acknowledging a request twice now throws. See <doc:UpdatingInteractionHandlers#Acknowledge-each-request-once>.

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

## Unwrap the workspace for an interaction

For apps installed on an Enterprise organization, Slack can send `team: null`. The `team` property is now optional on `BlockActionsPayload`, `BlockSuggestionPayload`, `GlobalShortcutPayload`, `MessageShortcutPayload`, `ViewSubmissionPayload` and `ViewClosedPayload`. Use optional chaining or unwrap the team where you need workspace information.

```swift
let teamId = payload.team?.id
```
