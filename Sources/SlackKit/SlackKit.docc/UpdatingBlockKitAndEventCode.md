# Updating Block Kit and Event Code

Handle the new Block Kit and event cases, and check the settings and events that behave differently.

## Overview

2027.1.0 adds blocks, elements and events, and lets Block Kit enums carry a block or element that SlackBlockKit does not model. Code that builds blocks keeps working; code that switches over them exhaustively needs new cases or `default`.

## Block Kit enums

`Block`, `View` and the element enums gained `.unknown(type:payload:)`. A block or element type that SlackBlockKit does not model is decoded into it instead of failing the whole response or payload.

| Enum | New cases |
|---|---|
| `Block` | `.alert`, `.authProvider`, `.card`, `.carousel`, `.contextActions`, `.dataTable`, `.dataVisualization`, `.layout`, `.plan`, `.table`, `.unknown` |
| `ActionElementType`, `SectionAccessory` | `.workflowButton`, `.unknown` |
| `InputElementType` | `.urlInput`, `.unknown` |
| `RichTextContentElement` | `.attachmentMention`, `.canvas`, `.canvasMessageUnfurl`, `.canvasUserMention`, `.citation`, `.file`, `.listRecord`, `.messageMention`, `.salesforceDataField`, `.tag`, `.workflowMention`, `.workObjectMention`, `.unknown` |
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

`View` needs a case even where your app only handles views it built itself, such as after `render()` in the DSL:

```swift
switch view {
case .modal(let modal):
    open(modal)
case .homeTab, .unknown:
    break
}
```

The new blocks and elements have their own types: `AlertBlock`, `AuthProviderBlock`, `CardBlock`, `CarouselBlock`, `ContextActionsBlock`, `DataTableBlock`, `DataVisualizationBlock`, `LayoutGridBlock`, `PlanBlock`, `TableBlock`, `FeedbackButtonsElement`, `IconButtonElement`, `URLInputElement`, `WorkflowButtonElement` and `FeedbackButtonObject`.

## Other Block Kit changes

- `MultiStaticSelectElement.options` is optional, and `optionGroups` is new. Unwrap `options` where you read it.
- `TimePickerElement.timezone` is new.

## Check the settings that now take effect

2026.x wrote these properties with camelCase keys, which Slack ignored. They now use Slack's snake_case keys, so a setting that had no effect before changes what users see, without a compiler error. Decide for each whether you want it:

| Property | Now takes effect |
|---|---|
| `ConversationFilterObject.excludeBotUsers`, `excludeExternalSharedChannels` | Conversation menus leave out direct messages with bots, or channels shared with other organizations. Check that the filter still allows the menu's initial conversation. |
| `DispatchActionConfigurationObject.triggerActionsOn` | An input with `dispatchAction` sends `block_actions` when the setting says, instead of at Slack's default. With `.onCharacterEntered`, your handler runs while the user types. |

`TriggerObject.customizableInputParameters` changed in the same way. 2026.x had no block that sends it, but JSON of these three types that your app stored with 2026.x loses the properties above when you decode it.

## Events

`Event` gained 22 cases. Exhaustive `switch` statements over `Event` need them or `default`:

- `.agentSessionStopped` and `.agentSessionTitleChanged`
- `.userConnection` and `.userConnectionStatusRequested`
- `.appInstalled`, `.appDeleted` and `.appUninstalledTeam`
- `.assistantThreadStarted` and `.assistantThreadContextChanged`
- `.messageMetadataPosted`, `.messageMetadataUpdated` and `.messageMetadataDeleted`
- `.sharedChannelInviteReceived`, `.sharedChannelInviteAccepted`, `.sharedChannelInviteApproved` and `.sharedChannelInviteDeclined`
- `.appContextChanged`, `.entityCommentsRequested`, `.entityDetailsRequested`, `.functionExecuted`, `.managedAppDeleted` and `.userGuestStatusChanged`

Handlers registered with `router.onEvent(_:)` for a type are unaffected.

2026.x delivered these events as `.unsupported` with the event's type. Code that matched one, such as `case .unsupported("function_executed")`, still compiles but no longer runs. Use the new case or register a typed handler such as `router.onEvent(FunctionExecutedEvent.self)`.
