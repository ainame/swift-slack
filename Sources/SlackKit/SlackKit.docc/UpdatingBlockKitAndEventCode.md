# Updating Block Kit and Event Code

Handle the new Block Kit and event cases in exhaustive `switch` statements.

## Overview

2027.1.0 adds blocks, elements and events, and lets Block Kit enums carry a block or element that SlackBlockKit does not model. Code that builds blocks keeps working; code that switches over them exhaustively needs new cases or `default`.

## Block Kit enums

`Block`, `View` and the element enums gained `.unknown(type:payload:)`. A block or element type that SlackBlockKit does not model is decoded into it instead of failing the whole response or payload.

| Enum | New cases |
|---|---|
| `Block` | `.alert`, `.authProvider`, `.card`, `.carousel`, `.contextActions`, `.plan`, `.unknown` |
| `ActionElementType`, `SectionAccessory` | `.workflowButton`, `.unknown` |
| `InputElementType` | `.urlInput`, `.unknown` |
| `ContextElementType`, `RichTextElementType`, `View` | `.unknown` |

```swift
switch block {
case .section(let section):
    render(section)
case .unknown(let type, _):
    logger.debug("Skipping unsupported block \(type)")
default:
    break
}
```

The new blocks and elements have their own types: `AlertBlock`, `AuthProviderBlock`, `CardBlock`, `CarouselBlock`, `ContextActionsBlock`, `PlanBlock`, `FeedbackButtonsElement`, `IconButtonElement`, `URLInputElement`, `WorkflowButtonElement` and `FeedbackButtonObject`.

## Other Block Kit changes

- `MultiStaticSelectElement.options` is optional, and `optionGroups` is new. Unwrap `options` where you read it.
- `TimePickerElement.timezone` is new.
- `ConversationFilterObject`, `TriggerObject` and `DispatchActionConfigurationObject` now read and write Slack's snake_case keys. Filters built by apps used keys that Slack ignored before, so a filter such as `excludeBotUsers` now takes effect.

## Events

`Event` gained nine cases. Exhaustive `switch` statements over `Event` need them or `default`:

- `.agentSessionStopped` and `.agentSessionTitleChanged`
- `.userConnection` and `.userConnectionStatusRequested`
- `.appContextChanged`, `.entityCommentsRequested`, `.functionExecuted`, `.managedAppDeleted` and `.userGuestStatusChanged`

Handlers registered with `router.onEvent(_:)` are unaffected.
