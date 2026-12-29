# Changed Model Properties

Update code that reads a property whose type or name changed, a dictionary, or a value with several shapes, and tests that build models.

## Overview

Most properties keep their name and type. The ones below changed because 2027.1.0 models follow the Java SDK's declarations. The properties whose type differs from that declaration, because Slack sends another JSON type, say so in their documentation comment.

## Changed properties

| Property | Before | After |
|---|---|---|
| `File` image sizes (`originalW`, `thumb360W`, ...) | `String?` | `Int?` |
| `Message._type`, `Action._type`, `Bookmark._type` | `String` | `String?` |
| `WorkflowStepOutput.type` | `type` | `_type` |
| `AppRequest.message` | `Message?` | `String?` |
| `Field.alt` (attachment fields) | `String?` | removed; `Field` has `title`, `value` and `short` |
| `ConversationsKickResponse.errors`, `AdminFunctionsPermissionsLookupResponse.errors` | `Errors?` | `OpenAPIValueContainer?` |
| `ReactionsGetResponse._type` | `String` | `String?` |
| `ResponseMetadata.warnings` | `[OpenAPIValueContainer]?` | `[String]?` |
| `File.attachments` | `[OpenAPIValueContainer]?` | `[Attachment]?` |
| `Attachment.videoHtml` | `String?` | `AttachmentVideoHtml?` (see below) |
| `Attachment.videoHtmlWidth`, `videoHtmlHeight` | `Int?` | `Double?` |
| `MessageChangedEvent.previousMessage` | `Message?` | `MessageChangedEventPreviousMessage?` (see below) |
| Workflow step form elements `isLong`, `defaultValue`, `enumValues` | | `long`, `_default`, `_enum` |

## Dictionaries

A JSON object with arbitrary keys becomes a struct that wraps the dictionary in `additionalProperties`. Lookups by key read as before; other dictionary operations go through `additionalProperties`:

```swift
let field = user.profile?.fields?["Xf123"]?.value
let input = workflow.steps?.first?.inputs?["message"]
let keys = user.profile?.fields?.additionalProperties.keys
```

## Values with several shapes

A few fields can arrive in more than one JSON shape. They are enums with a read-only accessor per shape:

```swift
// Attachment.video_html: a string of HTML or an object with `source`
let html = attachment.videoHtml?.html
let source = attachment.videoHtml?.video?.source

// message_changed: the previous message, or nothing
let before = event.previousMessage?.message

// admin.workflows.search: workflow step input values
let value = input?.value
let text = value?.stringValue          // "hello"
let users = value?.stringValues        // ["U1", "U2"]
let blocks = value?.interactiveBlocks  // [Block]
let flag = value?.boolValue            // true
let form = value?.form                 // elements and required

// Lists cell values, whose JSON type depends on the column
let checked = field.value?.boolValue
```

To build one, use the enum case: `Attachment(videoHtml: .case1("<iframe>…</iframe>"))`.

## Building models in tests

Every model has a memberwise initializer with defaulted optional arguments, now including events. Arguments follow the Java SDK's field order, which differs from the alphabetical order before, so reorder the labels:

```swift
// Before
Components.Schemas.ChatPostMessageResponse(channel: "C1", ok: true)

// After
Components.Schemas.ChatPostMessageResponse(ok: true, channel: "C1")
let event = MessageEvent(_type: "message", text: "hello")
```

Dictionaries need their wrapper: `User.ProfilePayload(fields: .init(additionalProperties: ["Xf123": .init(value: "Engineering")]))`.

## Known gaps

- `IMCreatedEvent.channel` is an untyped object, because the Java SDK has not modelled it yet.
- `Conversation` no longer has fields that only appeared in other methods' samples, such as `memberCount` and `isFrozen`. Admin APIs that return them have their own response types (`AdminConversationsSearchResponse`).
