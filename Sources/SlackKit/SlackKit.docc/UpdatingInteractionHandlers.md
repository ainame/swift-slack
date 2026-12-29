# Updating Interaction Handlers

Replace the router and acknowledgement APIs that 2027.1.0 removed.

## Overview

2027.1.0 removes APIs that 2026.x deprecated and makes `team` optional for block actions, block suggestions, global and message shortcuts, view submissions and view closures. Except for `SocketModeOptions`, each removed API has a deprecation warning in 2026.10.2 that names its replacement, so building with 2026.10.2 first shows where you use them.

Some of the changes on this page have no compiler error. <doc:MigratingTo2027#Check-the-changes-without-a-compiler-error> lists them.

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

To handle every action in a view, use `onInteractive(_:)`, which receives the interactions that no other handler matches. A router has one such handler, so add the check to yours if you already have one:

```swift
router.onInteractive { context, envelope in
    guard case let .blockActions(payload) = envelope.body,
          payload.callbackId == "approval_modal" else { return }
    try await context.ack()
}
```

## Read the interacted elements from blockActions

`BlockActionsPayload.actions` decoded the interacted elements as Block Kit element definitions, without their selected values. Read `blockActions`, which has each action's `actionId`, `blockId` and selected values:

```swift
// Before
let element = payload.actions?.first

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

In 2026.x, Socket Mode ran any number of handlers at a time. It now runs up to 64. While all of them are busy:

- Interactions and slash commands are not acknowledged, so Slack shows the user an error.
- Up to 64 events are acknowledged and wait in memory. They are lost if the process ends.
- Further events are not acknowledged, so Slack may deliver them again.

A handler counts until it returns, even after `ack()`. If yours run for a long time, raise the limit to suit your load:

```swift
mode: .socketMode(configuration: .init(maxConcurrentHandlers: 200))
```

## Check what relies on Socket Mode ending

In 2026.x, `SlackApp.run()` reconnected when Slack closed the connection and after a read timeout, and threw other network errors. With `autoReconnectWhenDisconnected`, which is on by default, it now reconnects after any network error, and after a temporary failure to open a connection. It waits up to 30 seconds between attempts, or longer if Slack asks for it. Errors before the first connection, and permanent ones such as `invalid_auth`, still end it. It also returns after a graceful shutdown, once running handlers finish.

Most apps need no changes. If yours relies on `run()` ending after a network error, for example to let a supervisor restart the process, you can turn reconnection off. This does not bring the 2026.x behavior back: `run()` then also returns, without an error, whenever Slack closes the connection, which it does regularly to refresh it. Something has to start the app again in both cases. A process that ends after `run()` returns normally usually exits with code 0, which systemd's `Restart=on-failure`, for example, doesn't restart:

```swift
mode: .socketMode(configuration: .init(autoReconnectWhenDisconnected: false))
```

## Check what relies on the HTTP response

In 2026.x, HTTP mode responded to Slack after the handler finished, even if it called `ack()` first. The response is now ready right away for an event, and when the handler calls `ack()` for a slash command or interaction. The handler continues in a task that belongs to the app, so slow work in an event handler or after `ack()` no longer delays the response. A modal that `ack(responseAction: .update, view:)` shows while the handler works now appears before the handler's later `views.update`. Commands and interactions still have to call `ack()` within three seconds. Most apps need no changes. Check yours if:

- It runs on a platform that suspends the process once it has responded, such as AWS Lambda. Handlers may not finish there, so pass `configuration: .init(processBeforeResponse: true)` to `.http` to respond after the handler finishes. The whole handler then has three seconds. Unlike in 2026.x, Slack gets a 500 if a handler throws, even after `ack()`, and delivers an event again. Catch errors that should not be retried, and make sure that handling an event twice does no harm.
- Its handlers read task-local values that the server sets for each request. They no longer reach handlers.
- It limits open requests to limit how many handlers run. Limit the work itself instead.
- It has its own `HTTPServerAdapter`. `run(handler:)` has to return only when the server stops: the app then answers later events, interactions and slash commands with a `503`.

An event that was answered is lost if the process ends before its handler finishes, because Slack does not deliver it again. `SlackApp.run()` waits for running handlers after the server stops, so shut the app down gracefully, as in [Running with ServiceLifecycle](https://ainame.github.io/swift-slack/documentation/slackapp/gettingstarted#Running-with-ServiceLifecycle).

## Log the details of handler errors

When a handler throws, swift-slack now logs only the type of the error, because the description of a failed Web API call includes the request, such as the message text. In Socket Mode, the message also changed from `App Level Error` to `Socket Mode handler failed`. In HTTP mode, the messages still start with `Failed to process Slack event request` or `Failed to process Slack HTTP request`. Update alerts that match the old message or text from the error. To log more, register `onError(_:)` and choose what is safe to write:

```swift
let logger = Logger(label: "MyApp")

router.onError { _, _, error in
    logger.error("Handler failed: \(error)")
}
```

## Check the token in custom step interactions

When Slack sends a token with a button, menu or modal that belongs to a custom step in Workflow Builder, `client` and `say` now use that token, as Bolt does. In 2026.x they used your app's bot token. If a handler needs the bot token, for example for a scope that the step's token lacks, call the Web API with the `client` of a `Slack` that you create with that token.

## Unwrap the workspace for an interaction

For apps installed on an Enterprise organization, Slack can send `team: null`. The `team` property is now optional on `BlockActionsPayload`, `BlockSuggestionPayload`, `GlobalShortcutPayload`, `MessageShortcutPayload`, `ViewSubmissionPayload` and `ViewClosedPayload`. Use optional chaining or unwrap the team where you need workspace information.

```swift
let teamId = payload.team?.id
```
