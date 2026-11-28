# Renamed and Nested Model Types

Find the 2027.1.0 type for each model type your code names.

## Overview

Some model names changed, and objects that the Java SDK declares inside one response or event became nested types of it. Find the type your code names in the tables below. For properties whose type or name changed, see <doc:ChangedModelProperties>.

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
