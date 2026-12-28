# Migrating to 2027.1.0

Upgrade an app from swift-slack 2026.x to 2027.1.0.

## Overview

2027.1.0 replaces the Web API response and event models, and removes the `SlackModels` module and the APIs that 2026.x deprecated. Requests, method names, response and event type names, `Event` cases and typed handlers such as `router.onEvent(AppMentionEvent.self)` keep working.

Upgrading from a 2027.1.0 beta? Read the changes since your beta in the [changelog](https://github.com/ainame/swift-slack/blob/main/CHANGELOG.md) instead.

> Important: Every app needs to require 2027.1.0, because SwiftPM does not resolve a 2027 release from a `2026.x` requirement. The minimum Swift version stays 6.2, and the minimum macOS version is now 15.
>
> ```swift
> .package(url: "https://github.com/ainame/swift-slack.git", from: "2027.1.0"),
> ```

## Update the parts of your app that need it

After updating the package, build your app. Each page below covers one part of an app; read only the ones your compiler errors point to, and the second one for changes that the compiler can't show. A small bot that calls the Web API, reads responses through property chains and handles events usually needs only the first, and often only its first section.

- <doc:UpdatingModelCode>: your app depended on `SlackModels`, or names Web API and event model types in its own signatures, helpers or tests.
- <doc:UpdatingInteractionHandlers>: your app uses `onBlockAction`, `payload.actions`, `ack(responseAction: .clear, view:)` or `payload.team`, calls `ack` more than once for a request in Socket Mode, which now throws, passes `SocketModeOptions`, runs many handlers at a time in Socket Mode, or uses HTTP mode, which now responds before a handler finishes.
- <doc:UpdatingBlockKitAndEventCode>: your app switches exhaustively over `Block`, `View`, a Block Kit element enum or `Event`.

## Topics

### Parts of an App

- <doc:UpdatingModelCode>
- <doc:UpdatingInteractionHandlers>
- <doc:UpdatingBlockKitAndEventCode>
