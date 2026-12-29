# Updating Model Code

Update code that depended on `SlackModels`, names Web API and event model types, or implements `APIProtocol`.

## Overview

swift-slack 2027.1.0 replaces its Web API response and event models. Earlier releases inferred them from recorded JSON samples; from 2027.1.0 they follow the model classes of Slack's official [Java SDK](https://github.com/slackapi/java-slack-sdk), so they also describe fields that a sample happened to lack. Block Kit types stay hand-written.

Code that reads responses and events through property chains and type inference rarely needs more than replacing `SlackModels`. The rest of this page matters where your own signatures, stored properties, helpers or tests name a model type.

## Replace SlackModels

2027.1.0 removes the `SlackModels` product. Its shared models, such as `User`, `Message`, `File` and `Conversation`, are now in `SlackClient` as `Components.Schemas.<Name>`, with a top-level alias of the same name, and `SlackKit` re-exports them. Remove the product, replace `import SlackModels` with `import SlackKit`, or `import SlackClient` outside apps, and replace `SlackModels.` prefixes with `Components.Schemas.` or drop them:

```swift
// Before
.product(name: "SlackKit", package: "swift-slack"),
.product(name: "SlackModels", package: "swift-slack"),

import SlackModels
func render(_ user: SlackModels.User) -> String

// After
.product(name: "SlackKit", package: "swift-slack"),

import SlackKit
func render(_ user: Components.Schemas.User) -> String
```

Response types have no top-level alias: keep writing `Components.Schemas.ChatPostMessageResponse`. If your app declares its own `User`, `Message` or `File`, or imports SwiftUI (`App`, `Section`), keep the qualified spelling or add your own alias:

```swift
typealias SlackUser = SlackClient.Components.Schemas.User
```

## What changed in the models

- **Top-level model classes are shared; nested ones are not.** Where the Java SDK uses its shared `Message` or `File` class, Web API responses and events now use the same Swift type. Where it declares a class inside a response or event, that type is a nested `<Property>Payload` type specific to it, so a helper that takes `Message` no longer accepts `event.message` in a `message_changed` handler.
- **Some shared models were renamed** to the Java SDK's names, such as `Channel` to `Conversation` and `Member` to `User`.
- **Models gained fields.** Fields that a single recorded sample happened to lack are now present. Across the 268 Web API responses of 2026.10.2, 131 top-level properties are new and none are gone.
- **Every generated property is optional except `ok` on responses and `_type` on events.** Slack omits fields depending on the method, the object and the workspace.
- **Some properties changed type or name**, dictionaries are wrapped in `additionalProperties`, and memberwise initializers follow the Java SDK's field order.

## Events

Event types are aliases of `Components.Schemas` types declared in `SlackApp`. Handlers registered for a type, such as `router.onEvent(MessageEvent.self)`, are unchanged. Exhaustive `switch` statements over `Event` need new cases, and some events are no longer `.unsupported`; see <doc:UpdatingBlockKitAndEventCode#Events>. Events gained the fields the Java SDK declares and use shared models where it does (`MessageEvent.files` is `[File]?`); see <doc:RenamedAndNestedModelTypes#Types-owned-by-one-response-or-event> for the nested ones.

## Add the new operations to your own APIProtocol

`APIProtocol` requires a method for each Web API method in the traits you enable, and 2027.1.0 adds 97 of them. A type of yours that conforms to it, such as a test double, no longer compiles if you enable a trait that gained some. Add the ones the compiler names; a test double can throw from those that your tests don't call:

```swift
struct UnimplementedError: Error {}

func assistantSearchInfo(
    _ input: Operations.AssistantSearchInfo.Input
) async throws -> Operations.AssistantSearchInfo.Output {
    throw UnimplementedError()
}
```

Enabling only the traits your app needs keeps the list short; see <doc:/SlackClient/Traits>. Code that calls the generated `Client`, or takes `any APIProtocol`, doesn't change.

## Topics

### Model Reference

- <doc:RenamedAndNestedModelTypes>
- <doc:ChangedModelProperties>
