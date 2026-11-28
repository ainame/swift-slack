# Migrating to 2027.1.0

Upgrade an app from swift-slack 2026.x to 2027.1.0.

## Overview

2027.1.0 replaces the Web API response and event models, removes the `SlackModels` module and the APIs that 2026.x deprecated, and raises the macOS minimum to 15. Requests, method names, response and event type names, `Event` cases and typed handlers such as `router.onEvent(AppMentionEvent.self)` keep working.

Upgrading from a 2027.1.0 beta? Read the changes since your beta in the [changelog](https://github.com/ainame/swift-slack/blob/main/CHANGELOG.md) instead.

Work through these steps in order. A small bot that calls the Web API, reads responses through property chains and handles events usually needs only the first two. For the rest, build your app and open the page that matches the compiler errors you see.

1. <doc:MigratingTo2027#Update-the-package>: require 2027.1.0, remove `SlackModels` and raise the macOS deployment target to 15.
2. <doc:MigratingTo2027#Replace-SlackModels-imports>: import `SlackKit` or `SlackClient` instead.
3. <doc:UpdatingModelTypes>: a model type no longer exists, or a value no longer converts to a type your helper takes, such as `event.message` in a `message_changed` handler.
4. <doc:ChangedModelProperties>: a property changed its type or name, a dictionary needs `additionalProperties`, or a model initializer in a test no longer compiles.
5. <doc:UpdatingInteractionHandlers>: `onBlockAction`, `payload.actions`, `ack(responseAction: .clear, view:)` or `payload.team` no longer compiles.
6. <doc:UpdatingBlockKitAndEventCode>: a `switch` over `Block`, `View`, a Block Kit element enum or `Event` is no longer exhaustive.

## Update the package

Require 2027.1.0, remove the `SlackModels` product, and raise the macOS deployment target to 15. SwiftPM does not resolve a 2027 release from a `2026.x` requirement. The minimum Swift version stays 6.2.

```swift
// Before
platforms: [.macOS(.v14)],
dependencies: [
    .package(url: "https://github.com/ainame/swift-slack.git", from: "2026.10.2"),
],
// ...
.product(name: "SlackKit", package: "swift-slack"),
.product(name: "SlackModels", package: "swift-slack"),

// After
platforms: [.macOS(.v15)],
dependencies: [
    .package(url: "https://github.com/ainame/swift-slack.git", from: "2027.1.0"),
],
// ...
.product(name: "SlackKit", package: "swift-slack"),
```

## Replace SlackModels imports

Shared models such as `User`, `Message`, `File` and `Conversation` moved from `SlackModels` to `SlackClient`, as `Components.Schemas.<Name>` with a top-level alias of the same name. Replace `import SlackModels` with `import SlackClient`, or with `import SlackKit` in apps, and replace `SlackModels.` prefixes with `Components.Schemas.` or drop them:

```swift
// Before
import SlackModels
func render(_ user: SlackModels.User) -> String

// After
import SlackKit
func render(_ user: Components.Schemas.User) -> String
```

Response types have no top-level alias: keep writing `Components.Schemas.ChatPostMessageResponse`. If your app declares its own `User`, `Message` or `File`, or imports SwiftUI (`App`, `Section`), keep the qualified spelling or add your own alias:

```swift
typealias SlackUser = SlackClient.Components.Schemas.User
```

## Topics

### Migration Steps

- <doc:UpdatingModelTypes>
- <doc:ChangedModelProperties>
- <doc:UpdatingInteractionHandlers>
- <doc:UpdatingBlockKitAndEventCode>
