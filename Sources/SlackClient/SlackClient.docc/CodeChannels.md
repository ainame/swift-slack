# Code channels

Show an agent's work in a Slack Code channel with typed properties, commands, and views.

## Overview

A Slack Code channel is a channel where the whole channel is one agent session. Enable the `WebAPI_Agents` package trait (see <doc:Traits>) and give the app the `code_channels:manage` scope. In the app manifest, set `features.code_channels.enabled` to `true`; with signed HTTP requests, also set `slash_command_url`, which Socket Mode apps leave out. The generated `AppManifest` has these settings in `features.codeChannels`.

The typed helpers on your Slack client cover the calls that take structured arguments:

- ``APIProtocol/setCodeChannelProperties(channelId:properties:agentResource:)``
- ``APIProtocol/setCodeChannelCommands(channelId:commands:)``
- ``APIProtocol/setCodeChannelView(channelId:view:)``

Each returns Slack's response, including its `warning`, and throws ``CodeChannel/Error`` when Slack answers `"ok": false`. Transport and unexpected HTTP failures propagate unchanged. The generated methods, such as `agentsConversationsSetView`, remain available for arguments the helpers do not cover.

### Create and end the channel

Create, archive, and title the channel with the generated methods. When to create or archive a channel is up to your app.

```swift
let output = try await client.agentsConversationsCreate(body: .json(.init(
    name: "fix-login-bug",
    originChannelId: event.channel,
    originMessageTs: event.ts,
)))

// Select the HTTP 200 response. This throws for an unexpected HTTP status.
let httpResponse = try output.ok

// Extract the decoded Slack response. HTTP 200 does not guarantee Slack accepted the request.
let response = try httpResponse.body.json
guard response.ok, let channelId = response.channelId else { return }

try await client.agentsSessionsRename(body: .json(.init(channelId: channelId, title: "Fix the login bug")))
try await client.agentsSessionsSetStatus(body: .json(.init(channelId: channelId, status: "active")))

// When the work is done:
try await client.agentsConversationsArchive(body: .json(.init(channelId: channelId)))
```

The session methods need the `chat:write` scope. Leave out `threadTs` in code channels, both in these calls and when streaming replies with ``APIProtocol/streamMessage(_:channel:threadTs:recipient:taskDisplay:blocks:sessionStatus:minimumInterval:logger:isolation:)`` or ``APIProtocol/makeStreamingMessage(channel:threadTs:recipient:taskDisplay:blocks:sessionStatus:minimumInterval:logger:)`` (see <doc:StreamingMessages>).

### Set the context bar and resource

```swift
try await client.setCodeChannelProperties(
    channelId: channelId,
    properties: .init(
        contextBarItems: [
            .init(key: "branch", label: "fix-login", icon: .branch),
            .init(key: "ci", label: "CI", icon: .terminal, url: ciURL, itemType: .info),
        ],
        summaryMessage: .init(messageTs: summaryTs),
    ),
    agentResource: .init(url: repositoryURL, resourceType: "repository", provider: "github"),
)
```

Slack updates only the properties you send, and answers `no_properties_provided` when you send none. `contextBarItems` replaces the whole bar: Slack keeps the first 5 items and adds a `warning` when you send more, and treats an `action` item that has a `url` as `info`, also with a `warning`. Set the session's title and status with `agentsSessionsRename` and `agentsSessionsSetStatus` rather than `setProperties`.

### Register commands

```swift
try await client.setCodeChannelCommands(
    channelId: channelId,
    commands: [
        .init(name: "review", description: "Review the current diff"),
        .init(name: "run", description: "Run a task", argumentHint: "[task]"),
    ],
)
```

The array replaces the commands your app registered in the channel; pass `[]` to clear them. A channel holds at most 10 commands across all agents. Register names without the slash: SlackApp's `Router.onSlashCommand` receives them with it, such as `/review`.

### Show views

```swift
try await client.setCodeChannelView(
    channelId: channelId,
    view: .html(key: "report.html", content: html, csp: .init(resourceDomains: ["https://cdn.example.com"])),
)
try await client.setCodeChannelView(
    channelId: channelId,
    view: .diff(content: diff, baseBranch: "main", headBranch: "fix-login"),
)
try await client.setCodeChannelView(
    channelId: channelId,
    view: .canvas(key: "notes", canvasId: canvasId, accessLevel: .comment),
)
```

Slack identifies HTML, Block Kit, keyed diff, and pull request views by type and key. It identifies canvas and list views by their resource IDs and ignores the canvas helper’s `key` argument. Use `.diff` for the channel’s Code tab or `.keyedDiff` for a separate tab. Use `.htmlFile` to attach an uploaded HTML file, `.list` to attach a Slack List with an optional `accessLevel`, or `.pullRequest` to show a GitHub pull request. HTML and diff content is limited to 1,000,000 bytes. Use `resourceDomains` on an HTML view's ``CodeChannel/CSP`` to allow external resources. A canvas view with `accessLevel: .comment` keeps channel members from editing it; `agentContentHash` is opaque to Slack, for detecting edits by people later.

Slack enforces these limits. The helpers do not check them, so a request beyond a limit fails with Slack's error code or succeeds with a `warning`.

### Known limitations

swift-slack's Web API and event models come from upstream java-slack-sdk, which does not yet model all of Slack Code:

- `conversationsInfo` does not return the code channel's summary message, views, or context bar item types. To read the views, use `sessionViews` in the `agentsConversationsListViews` response; its `views` is Slack's legacy list of HTML views.
- The `agentsConversationsListViews` and `agentsConversationsSetView` responses do not include a pull request view's URL.
- There is no `code_channel_action` event, so swift-slack cannot receive clicks on ``CodeChannel/ContextBarItem/ItemType/action`` items yet. Use `info` items until it can.

## Topics

### Helpers

- ``APIProtocol/setCodeChannelProperties(channelId:properties:agentResource:)``
- ``APIProtocol/setCodeChannelCommands(channelId:commands:)``
- ``APIProtocol/setCodeChannelView(channelId:view:)``

### Request values

- ``CodeChannel``
