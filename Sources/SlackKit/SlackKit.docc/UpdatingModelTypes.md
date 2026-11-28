# Updating Model Types

Find the 2027.1.0 type for each model type your code spells out.

## Overview

swift-slack 2027.1.0 replaces its Web API response and event models. Earlier releases inferred them from recorded JSON samples; from 2027.1.0 they follow the model classes of Slack's official [Java SDK](https://github.com/slackapi/java-slack-sdk), so they describe every field that SDK models rather than only the ones a sample happened to contain.

Code that reads responses and events through property chains and type inference rarely needs these steps. They matter where your own signatures, stored properties or helpers name a model type.

- **Top-level model classes are shared; nested ones are not.** Where the Java SDK uses its shared `Message` or `File` class, Web API responses and events now use the same Swift type. Where it declares a class inside a response or event, that type is specific to it (see <doc:UpdatingModelTypes#Types-owned-by-one-response-or-event>).
- **Models describe every field the Java SDK knows.** Fields that a single recorded sample happened to lack are now present. Across the 268 Web API responses, 469 top-level properties are new and none are gone.
- **Every property is optional except `ok` on responses and `_type` on events.** Slack omits fields depending on the method, the object and the workspace.

For properties whose type or name changed, see <doc:ChangedModelProperties>.

## Renamed shared models

Forty former `SlackModels` names still exist with the same meaning, including `User`, `Message`, `File`, `Attachment`, `Team`, `Usergroup`, `BotProfile`, `Reaction`, `Reminder`, `Bookmark` and `Call`. The rest were inferred names that now map to the Java SDK's types:

| Before | After |
|---|---|
| `Channel` in `conversations.*` responses | `Conversation` |
| `ResponseMetadata` in 30 responses | `ErrorResponseMetadata` (or `WarningResponseMetadata`), whichever the Java SDK's response class uses; paginated responses keep `ResponseMetadata` with `nextCursor` |
| `FileElement`, `ItemFile` | `File` |
| `Member` (`users.list`) | `User` |
| `Log` (`team.integrationLogs`) | `IntegrationLog` |
| `Comment` | `FileComment` |
| `Barrier` | `InformationBarrier` |
| `Item`, `Record`, `Subtask` (Lists) | `ListRecord` |
| `Files`, `Messages` (`search.*`) | `SearchResult` |
| `InviteElement` | `ConnectInvite` |
| `WorkflowConfiguration` | `WorkflowDraftConfiguration` or `WorkflowPublishedConfiguration` |
| `WorkflowStep` (`workflow_step_execute`) | `WorkflowStepExecution` |
| `APITestArgs` | `Components.Schemas.APITestResponse.ArgsPayload` |
| `Enterprise`, `Container` (interaction payloads) | unchanged names, now declared in `SlackApp` |
| `CodeChannel` (`ConversationProperties.codeChannel`) | `ConversationProperties.CodeChannelPayload`; `CodeChannel` now holds the Slack Code channel helpers |

## Types owned by one response or event

The Java SDK declares many objects inside a response or event class. They become nested types named after the property with a `Payload` suffix (`PayloadPayload` for array elements), and they are distinct types even when their names look alike.

| Property | Before | After |
|---|---|---|
| `MessageChangedEvent.message`, `MessageRepliedEvent.message` | `Message` | `<Event>.MessagePayload` |
| `MessageDeletedEvent.previousMessage` | `Message` | `MessageDeletedEvent.PreviousMessagePayload` |
| `FileCreatedEvent.file` and the other file events | `File` | `<Event>.FilePayload` (usually only `id`) |
| `ReactionAddedEvent.item`, `ReactionRemovedEvent.item`, ... | `Item` | `<Event>.ItemPayload` |
| `DndUpdatedEvent.dndStatus` | `DndStatus` | `DndUpdatedEvent.DndStatusPayload` |
| `MessageThreadBroadcastEvent.root` | `MessageRoot` | `MessageThreadBroadcastEvent.RootPayload` |
| `Message.edited`, `MessageEvent.edited`, ... | `Edited` | `<Owner>.EditedPayload` |
| `ReactionsGetResponse.message` | `Message` | `Components.Schemas.ReactionsGetResponse.MessagePayload` |
| `AdminConversationsGetConversationPrefsResponse.prefs` | `Prefs` | `Components.Schemas.AdminConversationsGetConversationPrefsResponse.PrefsPayload` |

A helper such as `func render(_ message: Message)` therefore no longer accepts `event.message` from a `message_changed` handler. Read the fields you need into your own value instead:

```swift
struct EditedText { var ts: String?; var text: String? }

router.onEvent(MessageChangedEvent.self) { _, _, event in
    let edited = EditedText(ts: event.message?.ts, text: event.message?.text)
    let before = event.previousMessage?.message?.text
}
```

Prefer type inference and property chains to spelling nested names out:

```swift
let whoCanPost = response.prefs?.whoCanPost?._type  // [String]?
let step = workflow.steps?.first                    // AppWorkflow.StepsPayloadPayload
```

## User and team profiles

`UserProfile` and `Profile` were shared before. The Java SDK has several profile shapes, so the type depends on where it comes from:

| Where | Type |
|---|---|
| `User.profile` (`users.info`, `users.list`, interaction payloads) | `User.ProfilePayload` |
| `users.profile.get`, `users.profile.set`, `users.setPhoto` | `Components.Schemas.<Response>.ProfilePayload` |
| `AppMentionEvent.userProfile` | `AppMentionEvent.UserProfilePayload` (a smaller shape without `email`) |
| `team.profile.get` | `Components.Schemas.TeamProfileGetResponse.ProfilePayload` |

`User.ProfilePayload` has no `name`, `isRestricted` or `isUltraRestricted`; read `user.name`, `user.isRestricted` and `user.isUltraRestricted` instead.

## Events

Event types are aliases of `Components.Schemas` types declared in `SlackApp`. Handlers registered with `router.onEvent(MessageEvent.self)` and `switch` statements over `Event` are unchanged. Events gained the fields the Java SDK declares and use shared models where it does (`MessageEvent.files` is `[File]?`); see <doc:UpdatingModelTypes#Types-owned-by-one-response-or-event> for the nested ones.
