# Renamed and Nested Model Types

Find the 2027 type for each model type your code names.

## Overview

Some model names changed, and objects that the Java SDK declares inside one response or event became nested types of it. Find the type your code names in the tables below. For properties whose type or name changed, see <doc:ChangedModelProperties>.

## Renamed shared models

Forty former `SlackModels` names still exist with the same meaning, including `User`, `Message`, `File`, `Attachment`, `Team`, `Usergroup`, `BotProfile`, `Reaction`, `Reminder`, `Bookmark` and `Call`. The rest were inferred names that now map to the Java SDK's types:

| Before | After |
|---|---|
| `Channel` in `conversations.*`, `users.conversations` and `admin.usergroups.listChannels` responses | `Conversation` |
| `ResponseMetadata` in 32 responses | `ErrorResponseMetadata` in 30, `WarningResponseMetadata` in `conversations.join`, and an untyped `OpenAPIValueContainer` in `entity.presentDetails`; paginated responses keep `ResponseMetadata` with `nextCursor` |
| `FileElement`, `ItemFile` | `File` |
| `Member` (`users.list`) | `User` |
| `Log` (`team.integrationLogs`) | `IntegrationLog` |
| `Comment` | `FileComment` |
| `Barrier` | `InformationBarrier` |
| `Item`, `Record`, `Subtask` (Lists) | `ListRecord` |
| `Files`, `Messages` (`search.*`) | `SearchResult` |
| `InviteElement` | `ConnectInvite` |
| `List` (`slackLists.items.info`) | `File` |
| `Section` (`canvases.sections.lookup`) | `CanvasDocumentSection` |
| `Manifest` (`apps.manifest.export`) | `AppManifest` |
| `Credentials` (`apps.manifest.create`) | `AppCredentials` |
| `Activity` (`admin.apps.activities.list`) | `AppActivity` |
| `Config` (`admin.apps.config.lookup`) | `AppConfig` |
| `Function` (`admin.functions.list`) | `AppFunction` |
| `WorkflowConfiguration` | `WorkflowDraftConfiguration` or `WorkflowPublishedConfiguration` |
| `WorkflowStep` (`workflow_step_execute`) | `WorkflowStepExecution` |
| `APITestArgs` | `Components.Schemas.APITestResponse.ArgsPayload` |
| `Enterprise`, `Container` (interaction payloads) | unchanged names, now declared in `SlackApp` |
| `Properties` (`Conversation.properties`) | `ConversationProperties` |
| `CodeChannel` (`Properties.codeChannel`) | `ConversationProperties.CodeChannelPayload`; `CodeChannel` now holds the Slack Code channel helpers |

## Types owned by one response or event

The Java SDK declares many objects inside a response or event class. They become nested types named after the property with a `Payload` suffix (`PayloadPayload` for array elements), and they are distinct types even when their names look alike.

| Property | Before | After |
|---|---|---|
| `MessageChangedEvent.message`, `MessageRepliedEvent.message` | `Message` | `<Event>.MessagePayload` |
| `MessageChangedEvent.previousMessage` | `Message` | `MessageChangedEventPreviousMessage`, whose `message` is a `MessageChangedEventPreviousMessage.Case1Payload` |
| `MessageDeletedEvent.previousMessage` | `Message` | `MessageDeletedEvent.PreviousMessagePayload` |
| `FileCreatedEvent.file` and the other file events | `File` | `<Event>.FilePayload` (usually only `id`) |
| `ReactionAddedEvent.item`, `ReactionRemovedEvent.item`, ... | `Item` | `<Event>.ItemPayload` |
| `DndUpdatedEvent.dndStatus` | `DndStatus` | `DndUpdatedEvent.DndStatusPayload` |
| `MessageThreadBroadcastEvent.root` | `MessageRoot` | `MessageThreadBroadcastEvent.RootPayload` |
| `Message.edited`, `MessageEvent.edited`, ... | `Edited` | `<Owner>.EditedPayload` |
| `ReactionsGetResponse.message` | `Message` | `Components.Schemas.ReactionsGetResponse.MessagePayload` |
| `AdminConversationsGetConversationPrefsResponse.prefs` | `Prefs` | `Components.Schemas.AdminConversationsGetConversationPrefsResponse.PrefsPayload` |

A helper such as `func render(_ message: Message)` therefore no longer accepts `event.message` from a `message_changed` handler, and no single model type fits both the new and the previous message. Read the fields you need into your own value instead:

```swift
struct EditedText { var ts: String?; var text: String? }

router.onEvent(MessageChangedEvent.self) { _, _, event in
    let after = EditedText(ts: event.message?.ts, text: event.message?.text)
    let previous = event.previousMessage?.message
    let before = EditedText(ts: previous?.ts, text: previous?.text)
}
```

The message types in these events have fewer properties than `Message`. For example, none of them has `username`, `metadata` or `permalink`.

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
