# Migrating to 2027.x

Upgrade an app from swift-slack 2026.x to a 2027 release.

## Overview

2027.1.0 replaces the Web API response and event models, and removes the `SlackModels` module and the APIs that 2026.x deprecated. Requests, method names, response and event type names, `Event` cases and typed handlers such as `router.onEvent(AppMentionEvent.self)` keep working.

This guide covers the changes in 2027.1.0, the first 2027 release. If you upgrade to a later one, also read the [changelog](https://github.com/ainame/swift-slack/blob/main/CHANGELOG.md) sections of the versions newer than 2027.1.0, up to yours. If your app already uses a 2027 release or beta, you only need the sections of the versions newer than the one you use.

> Important: Every app needs to change its version requirement, because SwiftPM does not resolve a 2027 release from a `2026.x` requirement. The one below also accepts later 2027 releases. The minimum Swift version stays 6.2, and the minimum macOS version is now 15.
>
> ```swift
> .package(url: "https://github.com/ainame/swift-slack.git", from: "2027.1.0"),
> ```

## Update the parts of your app that need it

After updating the package, build your app. Each page below covers one part of an app; read only the ones your compiler errors point to, then <doc:MigratingTo2027#Check-the-changes-without-a-compiler-error>. To have a coding agent do this, use <doc:MigratingTo2027Prompt>. A small bot that calls the Web API, reads responses through property chains and handles events usually needs only the first, and often only its first section.

- <doc:UpdatingModelCode>: your app depended on `SlackModels`, names Web API and event model types in its own signatures, helpers or tests, or has its own `APIProtocol` implementation, such as a test double.
- <doc:UpdatingInteractionHandlers>: your app uses `onBlockAction`, `payload.actions`, `ack(responseAction: .clear, view:)` or `payload.team`, calls `ack` more than once for a request in Socket Mode, which now throws, passes `SocketModeOptions`, runs many handlers at a time in Socket Mode, or uses HTTP mode, which now responds before a handler finishes.
- <doc:UpdatingBlockKitAndEventCode>: your app switches exhaustively over `Block`, `View`, a Block Kit element enum or `Event`, or reads `MultiStaticSelectElement.options`.

## Check the changes without a compiler error

These change what a running app does even if it builds without changes. Each affects only apps that match its description; the linked section says what to do.

- **A second `ack` throws in Socket Mode.** Look for handlers that can call `ack` more than once. See <doc:UpdatingInteractionHandlers#Acknowledge-each-request-once>.
- **HTTP mode responds before a handler finishes.** Look for apps that run on a platform such as AWS Lambda, read task-local values in handlers, limit open requests to limit handlers, or have their own `HTTPServerAdapter`. See <doc:UpdatingInteractionHandlers#Check-what-relies-on-the-HTTP-response>.
- **Socket Mode runs up to 64 handlers at a time.** Look for handlers that run for a long time. See <doc:UpdatingInteractionHandlers#Check-how-many-Socket-Mode-handlers-run-at-a-time>.
- **Socket Mode reconnects after any network error.** Look for apps that rely on `SlackApp.run()` ending, such as to restart the process. See <doc:UpdatingInteractionHandlers#Check-what-relies-on-Socket-Mode-ending>.
- **Logs name only the type of an error that a handler throws.** Look for apps without `onError(_:)`, and alerts on messages such as `App Level Error`. See <doc:UpdatingInteractionHandlers#Log-the-details-of-handler-errors>.
- **Interactions of a custom step use the step's token.** Look for handlers of buttons, menus and modals that belong to a Workflow Builder step. See <doc:UpdatingInteractionHandlers#Check-the-token-in-custom-step-interactions>.
- **Some Block Kit settings that Slack ignored now take effect.** Look for `ConversationFilterObject`, `DispatchActionConfigurationObject` and `TriggerObject`, and for `.filter(` and `.dispatchActionConfig(` in the DSL. See <doc:UpdatingBlockKitAndEventCode#Check-the-settings-that-now-take-effect>.
- **Nine events are no longer `Event.unsupported`.** Look for code that matches `.unsupported` by event type. See <doc:UpdatingBlockKitAndEventCode#Events>.

The list covers changes since 2026.10.2. If your app uses an earlier version, also read the [changelog](https://github.com/ainame/swift-slack/blob/main/CHANGELOG.md) from that version up to 2026.10.2.

## Migrate with a coding agent

<doc:MigratingTo2027Prompt> is a prompt to paste into a coding agent, such as Claude Code or Codex. The agent follows this guide, checks the list above against your code, and asks you about behavior that you may want to keep.

## Topics

### Parts of an App

- <doc:UpdatingModelCode>
- <doc:UpdatingInteractionHandlers>
- <doc:UpdatingBlockKitAndEventCode>

### Coding Agents

- <doc:MigratingTo2027Prompt>
