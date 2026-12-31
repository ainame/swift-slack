# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/2.0.0/),
and this project uses calendar versioning in the form `YYYY.M.PATCH`.
The `PATCH` segment is a release counter within the month, not a SemVer compatibility signal.
An optional `Maintenance` section records notable contributor improvements as a project-specific extension.
Each release groups its entries under `Library updates`, for swift-slack's own runtime, client, platform and toolchain changes, and `Slack API updates`, for changes that track upstream Slack API schemas such as Web API methods, models, events and Block Kit types. Both nest the usual categories.

## [Unreleased]

### Slack API updates

#### Added

* Added `SCIMClient` for the SCIM API 2.0, which manages the users and groups of an organization, and `AuditLogsClient` for the Audit Logs API, which reads its audit events. Both are separate from `Slack` because they need a user token instead of the app's bot token: of an administrator or owner for SCIM, and of an owner of the Enterprise organization for audit logs. The `SCIMAPI` and `AuditLogsAPI` traits, on by default, control them - #352

### Maintenance

* Updated SwiftFormat to 0.64.8 and kept the import order and line wrapping of 0.63.1, which 0.64 changes by default - #300

## [2027.1.0] - 2027-01-01

Web API responses and events are now generated from Slack's Java SDK, so they decode reliably and include more fields.

This release also adds APIs for agents, message streaming, and Workflow Builder custom steps, plus 97 Web API methods. Socket Mode and HTTP mode are more dependable too.

These notes cover changes since 2026.10.2. See the [changelog](https://github.com/ainame/swift-slack/blob/main/CHANGELOG.md) for the beta history.

**Upgrading from 2026.x:** follow [Migrating to 2027.x](https://ainame.github.io/swift-slack/documentation/slackkit/migratingto2027). To have a coding agent do it, use the [migration prompt](https://ainame.github.io/swift-slack/documentation/slackkit/migratingto2027prompt).

Require `from: "2027.1.0"`, because SwiftPM does not resolve a 2027 release from a `2026.x` requirement. The macOS minimum is now 15, and the Swift minimum stays 6.2. Most bots only need to replace the `SlackModels` product and `import SlackModels` with `SlackKit`. Some changes have no compiler error, so check [the list](https://ainame.github.io/swift-slack/documentation/slackkit/migratingto2027#Check-the-changes-without-a-compiler-error) even if your app builds.

### Library updates

#### Added

* Added `streamMessage` under `WebAPI_Chat` to stream any `AsyncSequence` of markdown, task updates, plans and Block Kit chunks into a message, with batching, backpressure, rate-limit retries and closing blocks. `makeStreamingMessage(channel:...)` controls the delivery of one message, including when Slack ends the session - #250, #255, #273, #274, #275, #304, #316
* Added custom steps for Workflow Builder. Declare a step's inputs and outputs with `SlackFunction`, and handle it with `Router.onFunction(_:handler:)` - #323
* Added typed `CodeChannel` helpers for the properties, commands and views of Slack Code channels - #255, #297, #302, #334
* Added `Router.onUnmatched(_:)` to handle requests that no handler matches - #285
* Added `Slack.Configuration.fromEnvironment(userAgent:)`, which reads the variables that `slack run` sets, and `Slack.Configuration(config:userAgent:)` for swift-configuration under the new `SwiftConfiguration` trait, which is off by default - #290
* Added `SocketModeConfiguration.maxConcurrentHandlers` and `pingInterval` - #307, #329
* Added `processBeforeResponse` to HTTP mode, as in Bolt for JavaScript and Python, to respond to Slack after the handler finishes, and `logger` to give handlers their own logger - #327, #329
* Added a "Migrating to 2027.x" guide to the SlackKit documentation, with a list of the changes that have no compiler error and a prompt for coding agents - #293, #295, #332
* Added the organization, installation and authorizations of an event to `EventsApiEnvelope`, and `retryNum` and `retryReason` to `SlackApp.EventContext` - #246

#### Changed

* **BREAKING**: Raised the macOS minimum from 14 to 15, which swift-configuration requires. Raise your app's deployment target - #290
* **BREAKING**: In HTTP mode, the response to Slack no longer waits for the handler to finish. It is ready right away for an event, and when the handler calls `ack()` for a slash command or interaction. On platforms that suspend the process once it has responded, such as AWS Lambda, set `processBeforeResponse`. Unlike in 2026.x, Slack then gets a 500 if a handler throws, even after `ack()`, and delivers an event again - #325, #327
* **BREAKING**: In Socket Mode, a second `ack` for the same request now throws `Slack.Error` and sends nothing, as in HTTP mode. Choose the response before acknowledging and return after an early `ack` - #317
* **BREAKING**: Socket Mode now runs up to 64 handlers at a time instead of any number. While all of them are busy, interactions and slash commands are not acknowledged, up to 64 events are acknowledged and wait in memory, and further events are left for Slack to deliver again. Raise `maxConcurrentHandlers` when handlers run for a long time - #303, #307, #329
* **BREAKING**: `SocketModeConfiguration` replaces the `SocketModeOptions` flags, and `.socketMode` takes it as `configuration` instead of `options`. Both flags are now properties, still on by default. Patterns over `SlackApp.Mode` need `case let .socketMode(configuration, logger)` and `case let .http(adapter, _, _)` - #327, #329
* In handlers for interactions that belong to a custom step, `client` and `say` now use the token Slack issued for that interaction, as Bolt does. Previously they used the app's bot token - #323
* With `autoReconnectWhenDisconnected`, Socket Mode now reconnects after any network error and after a temporary failure of `apps.connections.open`, with increasing delays. Previously only a read timeout was recovered and other errors ended `SlackApp.run()` - #307
* Raised the minimum versions of swift-openapi-runtime to 1.13.0, SwiftNIO to 2.106.0 and swift-websocket to 1.6.2 - #241, #303

#### Removed

* **BREAKING**: Removed the `SlackModels` module. Its shared models, such as `User`, `Message`, `File` and `Conversation`, are now `Components.Schemas` types in `SlackClient` with top-level aliases of the same name. Drop the product and replace `import SlackModels` with `import SlackKit`, or `import SlackClient` outside apps - #230
* **BREAKING**: Removed the APIs that 2026.10.2 deprecated. Use `onAction(_:blockId:handler:)` instead of `Router.onBlockAction(_:handler:)`, `BlockActionsPayload.blockActions` instead of `actions`, `ack(responseAction: .clear)` instead of `ack(responseAction: .clear, view:)`, and the correct spellings `BlockActionsPayload` and `onGlobalShortcut(_:handler:)` - #232, #233

#### Fixed

* **BREAKING**: swift-slack now accepts a null or missing workspace in interactions, which Slack sends for apps installed on an organization. `team` is now optional on `BlockActionsPayload`, `BlockSuggestionPayload`, `GlobalShortcutPayload`, `MessageShortcutPayload`, `ViewSubmissionPayload` and `ViewClosedPayload`. Use `payload.team?.id` or unwrap it - #255, #316
* Web API requests now declare the length of the form body they send. With the URLSession transport, messages containing non-ASCII text or Block Kit could be cut off without an error, and shorter requests could time out - #317
* Fixed form encoding for list arguments that Slack expects as comma-separated values, such as `users` in `usergroups.users.update`, and for numeric values of 0 and 1, which were sent as booleans - #282, #306, #317
* Socket Mode now accepts messages up to 1 MiB, including fragmented ones, instead of rejecting large events at 16 KiB, keeps running handlers across reconnects, and reports Slack's connection error instead of a missing URL - #255, #303, #307
* `SlackApp.run()` returns after a graceful shutdown in Socket Mode, once running handlers and queued events finish. It previously kept reopening the connection - #307
* Fixed building with the `Events` trait disabled - #247

#### Security

* Fixed a crash in HTTP mode when a request carried a malformed `x-slack-signature` header. Such requests now get `401 Unauthorized` - #307
* Logs no longer include the contents of failed Socket Mode payloads or, in either mode, the full description of an error that a handler throws, which could include message text. Register `Router.onError(_:)` to log the details you need - #303, #307

### Slack API updates

Changes that follow the upstream java-slack-sdk and slack-api-ref snapshots, synced in #282 (2026-11-14), #284 (2026-11-21), #297 (2026-12-01), #299 (2026-12-05), #302 (2026-12-12), and #306 (2026-12-19).

#### Added

* Added 97 Web API methods, including `agents.conversations.*`, `assistant.search.*`, Slackbot skills and skill sets, personal to-dos, work objects, managed apps, and administrator analytics, MCP servers, user groups and access. When you select traits yourself, enable `WebAPI_Slackbot` and `WebAPI_Todos` for the methods in those new groups - #243, #282, #284, #297, #299, #302, #306, #309
* Added the `count` and `page` request arguments to methods with traditional paging, such as `files.list` and `search.messages`, which could not read past the first page - #310
* Added 22 events: `agent_session_stopped`, `agent_session_title_changed`, `app_context_changed`, `app_deleted`, `app_installed`, `app_uninstalled_team`, `assistant_thread_context_changed`, `assistant_thread_started`, `entity_comments_requested`, `entity_details_requested`, `function_executed`, `managed_app_deleted`, `message_metadata_deleted`, `message_metadata_posted`, `message_metadata_updated`, `shared_channel_invite_accepted`, `shared_channel_invite_approved`, `shared_channel_invite_declined`, `shared_channel_invite_received`, `user_connection`, `user_connection_status_requested` and `user_guest_status_changed`. They previously arrived as `Event.unsupported`, so code that matches `.unsupported` by their type no longer runs. **Swift migration** — Handle the new cases in exhaustive switches over `Event` - #245, #282, #302, #306, #323, #336
* Added the alert, authentication provider, card, carousel, context actions, data table, data visualization, layout, plan and table blocks, workflow button, feedback button, icon button and URL input elements, and 12 rich text elements, such as canvases, citations, files and mentions. **Swift migration** — Handle the new cases in exhaustive switches over `Block`, `RichTextContentElement` and the element enums - #230, #265, #282, #299, #302, #306
* Added request arguments to existing methods, such as `includeFolders` for `bookmarks.list`, `viewId` for `slackLists.items.list`, `includeArchived` for `slackLists.download.get`, and options for tabbing a new canvas into a channel and checking a workspace's Slackbot availability - #282, #299
* Added fields to models, such as agent settings, workflows and OAuth settings in the app manifest, the active view on message and App Home events, the enterprise and teams of a `Usergroup`, and file, conversation and team metadata - #282, #284, #299, #302, #306
* The Block Kit enums and `View` gained `.unknown(type:payload:)`. A block or element type that SlackBlockKit does not model now decodes as `.unknown` instead of failing the whole response or event. **Swift migration** — Handle `.unknown` in exhaustive switches over `Block`, `View` and the element enums - #230
* Added options to existing Block Kit elements, such as `MultiStaticSelectElement.optionGroups`, `TimePickerElement.timezone`, a search input for static selects, and Slackbot prompts and user visibility for buttons - #230, #282, #306

#### Changed

* **BREAKING**: Web API response and event types are now generated from java-slack-sdk's model classes instead of being inferred from single recorded samples. They gain fields that the samples lacked, adding 131 top-level properties to the 268 existing responses, and every generated property is optional except `ok` on responses and `_type` on events. Some shared models have new names, such as `Conversation` for `Channel`, and objects that java-slack-sdk declares inside a response or event are nested types. Memberwise initializer arguments follow java-slack-sdk's field order - #230
* **BREAKING**: `MultiStaticSelectElement.options` is now optional, because a menu can have `optionGroups` instead. Unwrap it - #230
* **BREAKING**: Custom implementations of `APIProtocol`, including test doubles, must implement the new methods for their enabled Web API traits. The generated `Client` already does - #243, #282, #284, #297, #299, #302, #306

#### Fixed

* Fixed response decoding failures and dropped fields, such as `bots.info`, the missing `ResponseMetadata.nextCursor` for cursor pagination, `File` image sizes typed as `String`, and Slack Lists rows and message cells - #230, #282, #284
* **BREAKING**: `ConversationFilterObject`, `DispatchActionConfigurationObject` and `TriggerObject` now use Slack's snake_case keys. Slack ignored the previous keys, so settings such as `excludeBotUsers` and `triggerActionsOn` now take effect. Remove the ones you don't want - #230

### Maintenance

* Web API and event schemas are generated from java-slack-sdk's Java sources, parsed with tree-sitter. `make check-fixtures` decodes the fixture of every generated method and event and runs in CI. Node.js and quicktype are no longer needed; run `bundle install` before `make generate` - #172, #230
* Events that java-slack-sdk models but has not recorded can be generated from the payload of their upstream unit test. Generation fails when a copy drifts or once upstream records the event - #245
* Fixed `make generate` and `make test-scripts` failing in shells without a UTF-8 locale - #176
* `make doc` builds combined documentation, so articles can link to the documentation of other modules - #296
* Sped up `make generate` from about 125 to about 28 seconds by splitting generated Web API files by API namespace - #242
* Added `make test-e2e-release` to verify live Slack event delivery over Socket Mode and signed HTTP before publishing a release. See [the setup guide](https://github.com/ainame/swift-slack/blob/main/Tests/LiveSlack.md) - #305
* Added the `DemoApps/codex-agent` demo, a Slack agent that answers with Codex and streams its replies - #248, #249, #250, #255

## [2027.1.0-beta.9] - 2026-12-28

This beta adds custom steps for Workflow Builder and lets apps change how many Socket Mode handlers run at a time. HTTP mode now responds to events right away, and to commands and interactions when the handler calls `ack()`, instead of waiting for the handler to finish. If your HTTP app relies on the old timing, set `processBeforeResponse`. In Socket Mode, a handler that cancels its own task no longer makes the app drop queued events. If you’re upgrading from beta 8, update code that passes `options` or `pingInterval` to `.socketMode`, or that reads the values of a `SlackApp.Mode`.

### Library updates

#### Added

* Added custom steps for Workflow Builder. Declare a step's inputs and outputs with `SlackFunction`, and handle it with `Router.onFunction(_:handler:)`, which completes, fails or defers the step from the returned `FunctionResult`. To finish a deferred step from a button or modal handler, get it with `Context.function(_:)` and call `complete(_:)` or `fail(error:)`. See "Running Custom Steps for Workflow Builder" in the SlackApp documentation - #323
* **BREAKING**: Added `HTTPModeConfiguration` to `SlackApp.Mode.http`, with `processBeforeResponse` as in Bolt for JavaScript and Python. With `.http(adapter, configuration: .init(processBeforeResponse: true))`, HTTP mode responds to Slack after the handler finishes, which then has to take less than three seconds. If the handler throws, Slack gets a 500, even if the handler or `onError` called `ack()`, and delivers an event again. The default is `false`. Replace `case let .http(adapter)` with `case let .http(adapter, _, _)`; `.http(adapter)` still compiles - #327, #329
* Added `maxConcurrentHandlers` to `SocketModeConfiguration`, to change how many handlers can run at a time in Socket Mode. The default is still 64. Raise it when handlers run for a long time, because interactions and slash commands fail while all of them are busy - #329
* Added `logger` to `SlackApp.Mode.http`, to give handlers their own logger as in Socket Mode - #329

#### Changed

* In handlers for interactions that belong to a custom step, `client` and `say` now use the token Slack issued for that interaction, as Bolt does. Previously they used the app's bot token - #323
* **BREAKING**: `SocketModeConfiguration` replaces the `SocketModeOptions` flags, and `.socketMode` takes it as `configuration` instead of `options`. It has a property for each setting, and both flags are still on by default. Replace `options: [.autoReconnectWhenDisconnected]` with `configuration: .init(recoverFromAppError: false)`, `options: [.recoverFromAppError]` with `configuration: .init(autoReconnectWhenDisconnected: false)`, and `options: []` with `configuration: .init(autoReconnectWhenDisconnected: false, recoverFromAppError: false)`. In 2027.1.0-beta.6 to beta.8, `.socketMode` also took `pingInterval`: move it into the configuration, and replace `case let .socketMode(options, pingInterval, logger)` with `case let .socketMode(configuration, logger)` - #329
* **BREAKING**: In HTTP mode, the response to Slack no longer waits for the handler to finish. It is ready right away for an event, and when the handler calls `ack()` for a slash command or interaction. Previously, a handler that took longer than three seconds showed the user an error, or ran again when Slack delivered the event again. Most apps need no code changes, and code that moved slow work out of a handler only to respond in time is no longer needed. Handlers now run in the app's own tasks: task-local values of the HTTP request don't reach them, `run()` waits for them after the server stops, and an answered event is lost if the process ends before its handler finishes. Limiting open requests no longer limits running handlers. An `HTTPServerAdapter` has to stay in `run(handler:)` for as long as it serves requests. On platforms that suspend the process once it has responded, such as AWS Lambda, set `processBeforeResponse` - #325

#### Fixed

* Fixed a Socket Mode handler's cancellation of its own task carrying over to the next queued event, which stopped the app and dropped the queued events. This affected 2027.1.0-beta.6 to beta.8 - #324

### Slack API updates

The upstream java-slack-sdk and slack-api-ref snapshots are unchanged from 2027.1.0-beta.8.

#### Added

* Added `FunctionExecutedEvent` to swift-slack, generated from the java-slack-sdk model. `function_executed` was previously delivered as `Event.unsupported`. **Swift migration** — Handle `.functionExecuted` in exhaustive switches over `Event` - #323

## [2027.1.0-beta.8] - 2026-12-24

This beta fixes truncated Web API requests with URLSession and preserves longer streaming task details and output. If you’re upgrading from beta 7, check for duplicate `ack` calls in Socket Mode and unwrap `team` when reading the workspace from an interaction.

### Library updates

#### Changed

* **BREAKING**: In Socket Mode, a second `ack` for the same request now throws `Slack.Error` and sends nothing, as in HTTP mode. Previously both were sent. Choose the response before acknowledging and return after an early `ack`. A failed Socket Mode write still counts because Slack may have received the response - #317

#### Fixed

* Web API requests now declare the length of the form body they send. With the URLSession transport, messages containing non-ASCII text or Block Kit could be cut off without an error, and shorter requests could time out. The default AsyncHTTPClient transport was not affected - #317
* Fixed form encoding for 13 more list arguments that Slack documents as comma separated, such as `users` in `usergroups.users.update`, `channels` in `usergroups.create` and `usergroups.update`, and `team_ids` in `admin.conversations.search` - #317
* Streaming task details and output now retain up to 12,000 UTF-16 code units each. Task and plan titles allow 256 units. Truncation preserves whole characters - #316
* `streamMessage` and `StreamingMessage.Delivery.send` now log warnings from successful Slack calls, including when Slack drops excess tasks or blocks - #316

### Slack API updates

The upstream java-slack-sdk and slack-api-ref snapshots are unchanged from 2027.1.0-beta.7.

#### Fixed

* **BREAKING**: swift-slack now accepts a null or missing workspace on modal submissions, modal closures, external select suggestions and shortcuts. The `team` property is now optional on `ViewSubmissionPayload`, `ViewClosedPayload`, `BlockSuggestionPayload`, `GlobalShortcutPayload` and `MessageShortcutPayload`. Use `payload.team?.id` or unwrap the team - #316

## [2027.1.0-beta.7] - 2026-12-24

This beta lets Web API methods with traditional paging, such as `files.list` and `search.messages`, read past the first page. Upgrading from beta 6 needs no code changes.

### Slack API updates

Changes to the Web API requests generated from slack-api-ref. The upstream snapshots are the same as in 2027.1.0-beta.6.

#### Added

* Added the `count` and `page` request arguments to the ten Web API methods with traditional paging, taking them from slack-api-ref. `files.list`, `search.all`, `search.files`, `search.messages`, `stars.list` and `team.integrationLogs` can now read past the first page. `conversations.listConnectInvites` has only `count` - #310

## [2027.1.0-beta.6] - 2026-12-24

This beta improves Socket Mode reconnection and shutdown, bounds streaming backlogs, and fixes an HTTP signature validation crash. It also adds 69 Web API methods, events and Block Kit layouts. If you’re upgrading from beta 5, check the migration notes for Socket Mode, assistant search, custom Web API clients and exhaustive switches.

### Library updates

Changes to swift-slack's own runtime, client, platform and toolchain support.

#### Added

* Added backpressure to `streamMessage` and `StreamingMessage.Delivery.send`. They pause input consumption at 64 queued chunks and prepare only the next request when draining a backlog. - #304
* Added a "Migrating to 2027.1.0" guide to the SlackKit documentation for apps upgrading from 2026.x. It lists what every app must change, then links one page each for model code, interaction handlers, and Block Kit and event code, with reference tables for renamed types and changed properties under model code. It replaces `MIGRATING_TO_JAVA_DERIVED_MODELS.md` - #293, #295

#### Changed

* **BREAKING**: Added `pingInterval` to `SlackApp.Mode.socketMode`. Update patterns such as `.socketMode(let options, let logger)` to `.socketMode(let options, _, let logger)`. Existing calls default to a 10-second interval. Socket Mode closes the connection if Slack has not responded by the next ping - #307
* Socket Mode now runs up to 64 handlers at a time. It can queue 64 additional acknowledged events. Requests without capacity are left unacknowledged and may be retried. SwiftNIO 2.106.0 and swift-websocket 1.6.2 are now required. - #303, #307
* With `autoReconnectWhenDisconnected`, Socket Mode now reconnects after any network error and after a temporary failure of `apps.connections.open`, waiting up to 1 second at first and up to 30 seconds after repeated failures. Previously only a read timeout was recovered and other errors stopped the app. Errors before the first connection, and permanent ones such as `invalid_auth`, still stop it - #307

#### Fixed

* Socket Mode preserves the current bot credentials across reconnects, assembles fragmented messages up to 1 MiB and omits failed payloads and error descriptions from its logs. - #303
* Socket Mode reconnects without waiting for running handlers, and a read timeout no longer cancels them - #307
* `SlackApp.run()` returns after a graceful shutdown in Socket Mode, once running handlers and queued events finish. It previously kept reopening the connection - #307
* Fixed form encoding for administrator, managed app and workflow list arguments that java-slack-sdk sends as comma-separated values - #306

#### Security

* Fixed a crash in HTTP mode when a request carried a malformed `x-slack-signature` header. Such requests now get `401 Unauthorized` - #307
* HTTP mode logs only the type of an error that a handler throws. The full description of a failed Web API call included the request, such as the message text - #307

### Slack API updates

Changes that follow the upstream java-slack-sdk and slack-api-ref snapshots, synced in #297 (2026-12-01), #299 (2026-12-05), #302 (2026-12-12), and #306 (2026-12-19).

#### Added

* Added nine `slackbot.skillSets.*` Web API operations and the `SkillSet` model for managing collections of Slackbot skills. Added `apps.user.connection.bulkUpdate` and `apps.user.connection.requestAuth` for updating connection status in bulk and showing Slack's authentication modal - #297
* Added file-backed HTML, keyed diff, Slack List and pull request views to `CodeChannel.View`. The generated `agents.conversations.setView` request also exposes `fileId`, `listId` and `prUrl`. **Swift migration** — Handle the new cases in exhaustive switches over `CodeChannel.View` - #297
* Added swift-slack Web API support for OAuth user token exchange and two Work Object comment operations. Added Slackbot skill category and agent app options, bookmark folder options, and a Slack Lists view filter from slack-api-ref - #299
* Added support for `table` and `data_table` Block Kit layouts and their cells, including Block Kit DSL rendering. **Swift migration** — Handle `.table` and `.dataTable` in exhaustive switches over `Block` - #299
* Exposed conversation setup eligibility, record-channel naming flags, agent status metadata, skill categories and admin skill MCP servers, bookmark parent IDs, and external profile photos in swift-slack models from java-slack-sdk - #299
* Added 12 swift-slack Web API operations for work-object channels, external auth tokens, OAuth short token rotation, Slackbot feedback and traces, and personal to-dos. Enable `WebAPI_Todos` when selecting to-do operations explicitly - #302
* Added `app_context_changed` and active-view context on swift-slack message and app-home events. **Swift migration** — Handle `.appContextChanged` in exhaustive switches over `Event` - #302
* Added swift-slack layout grids, data visualizations, rich text canvas and mention elements, and preformatted language support. The Block Kit DSL renders both new blocks. **Swift migration** — Handle the new cases in exhaustive switches over `Block` and `RichTextContentElement` - #302
* Expanded the swift-slack app manifest model with agent settings, subscriptions, workflows, datastores, custom types, and OAuth settings from java-slack-sdk. Added Code Channel pull request status and set-view list IDs, and channel discoverability in admin search responses - #302
* Added 43 swift-slack Web API operations covering administrator analytics, permissions, audit anomaly allowlists, bulk channel properties, user groups and access, managed apps and collaborators, function distributions and workflow steps and triggers. Added managed app permission member lists and typed list arguments for six new admin methods - #306, #309
* Added three swift-slack events, `entity_comments_requested`, `managed_app_deleted`, and `user_guest_status_changed`. **Swift migration** — Handle the new cases in exhaustive switches over `Event` - #306
* Added static select search-input control, including the Block Kit DSL, and rich text citation, file, list record, Salesforce data field, and tag elements. **Swift migration** — Handle the new cases in exhaustive switches over `RichTextContentElement` - #306
* Added enterprise ID and teams to the generated swift-slack `Usergroup` model and agent app ID to `Skill` - #306

#### Changed

* **BREAKING**: Custom implementations of swift-slack’s `APIProtocol`, including test doubles, must implement the new operations for their enabled Web API traits. The generated `Client` already implements them - #297, #299, #302, #306
* **BREAKING**: The `channelTypes`, `contentTypes` and `termClauses` arguments of `assistant.search.context` now accept `[String]?` instead of `OpenAPIArrayContainer?`. Pass the array directly - #309

### Maintenance

* Added `make test-e2e-release` to verify live Slack event delivery over Socket Mode and signed HTTP before publishing a release. See [the setup guide](Tests/LiveSlack.md) for sandbox configuration. - #305
* `make doc` builds the documentation with swift-docc-plugin's experimental combined documentation instead of merging separately built archives, so articles can link to the documentation of the modules they depend on with absolute paths such as `<doc:/SlackClient/Traits>` - #296

## [2027.1.0-beta.5] - 2026-11-25

This beta lowers the Swift minimum back to 6.2 and raises the macOS minimum to 15. It adds `slack run` support with configuration read from the environment or swift-configuration, `Router.onUnmatched(_:)`, and Slackbot skills and plan blocks from the upstream schema updates. APIs may still change before the January 2027 release.

### Library updates

Changes to swift-slack's own runtime, client, platform and toolchain support.

#### Added

* Added `Router.onUnmatched(_:)` to handle requests that no handler matches in place of the warning, including slash commands, which have no catch-all handler. The handler can acknowledge the request; if it returns without acknowledging, swift-slack sends the empty acknowledgement it sends today, and if it throws, the request fails as with any other handler - #285
* Added `Slack.Configuration.fromEnvironment(userAgent:)`, which reads `SLACK_BOT_TOKEN`, `SLACK_APP_TOKEN` and `SLACK_SIGNING_SECRET`, the variables the Slack CLI sets for `slack run`. The DeepL translator demo can now run with `slack run`, and a new SlackApp configuration guide describes both readers and the `slack run` setup - #290
* Added the `SwiftConfiguration` trait and `Slack.Configuration(config:userAgent:)`, which reads `slack.botToken`, `slack.appToken` and `slack.signingSecret` from a swift-configuration `ConfigReader`. Through environment variables these are the same variables as `fromEnvironment`. The trait is not enabled by default - #290

#### Changed

* **BREAKING**: Raised the macOS minimum from 14 to 15, the minimum of swift-configuration, so the `SwiftConfiguration` trait's API needs no availability annotations. Raise your app's macOS deployment target to 15 - #290
* Reverted the Swift 6.4 minimum from 2027.1.0-beta.4 back to Swift 6.2. Beta.4 raised it to protect the streaming cleanup `chat.stopStream` with `withTaskCancellationShield`, but Swift 6.4 links that function so that apps fail to launch on macOS 26 and earlier with `Symbol not found: _swift_task_cancellationShieldPop` (#287). The cleanup stop again runs in an awaited task that does not inherit the cancellation, with the same behavior - #289

#### Fixed

* Fixed form encoding that serialized numeric request values of 0 and 1 as booleans - #282

### Slack API updates

Changes that follow the upstream java-slack-sdk and slack-api-ref snapshots, synced in #282 (2026-11-14) and #284 (2026-11-21).

#### Added

* Added swift-slack Web API operations for app icons (URL route), managed app permissions and assistant search, plus java-slack-sdk file skill/AI metadata, agent-session views and initiators, activity inputs, attachment thumbnails and app-level token rotation - #284
* Added 15 Web API methods for Slackbot skills, admin MCP server management, and canvas content retrieval. Enable `WebAPI_Slackbot` when selecting traits manually for non-admin Slackbot skill methods - #282
* Added request options for tabbing a new canvas into a channel, checking workspace Slackbot availability, and including archived items in a Slack Lists download. Added the java-slack-sdk conversation `is_file`, team `slackbot_availability`, and app manifest `user_connections` fields to the generated swift-slack models - #282
* **BREAKING**: Added `PlanBlock` and plan DSL support. Add `.plan` to exhaustive `Block` switches - #282
* Added Slackbot prompts and user visibility to `ButtonElement` and the Button DSL - #282
* **BREAKING**: Added `.userConnection` and `.userConnectionStatusRequested`. Add both cases to exhaustive `Event` switches - #282

#### Removed

* **BREAKING**: Removed `prUrl` from `agents.conversations.setView`, `CodeChannel.View.pullRequest`, and `CodeChannel.CSP.connectDomains` following the slack-api-ref request changes. Choose an HTML, diff, Block Kit, or canvas view and use `resourceDomains` for HTML resource origins - #282

#### Fixed

* **BREAKING**: Fixed swift-slack Slack Lists message cells to preserve message objects, permalink strings and mixed arrays. Replace direct message access with `ListRecordFieldMessage.message`, `.permalink` or `.messages` - #284
* Fixed swift-slack Slack Lists response decoding to preserve link data sent with camelCase keys. Encoding continues to use snake_case - #282

## [2027.1.0-beta.4] - 2026-11-07

This beta requires Swift 6.4 and changes streaming cancellation and cleanup behavior. It adds per-message delivery control and authentication provider blocks. APIs may still change before the January 2027 release.

### Added

* **BREAKING**: Added `AuthProviderBlock` and Block Kit DSL support for authentication provider connections, including account details, menus and fallback blocks. Exhaustive switches on `Block` must handle the new `.authProvider` case - #265
* Added `makeStreamingMessage(channel:...)`, which creates a `StreamingMessage.Delivery` for one message without making a request. Its `send(parts)` streams the message like `streamMessage`, its `notifySessionStopped()` ends delivery when Slack ends the session, even after the input has finished or while it is idle, and its `messageTs` exposes the message timestamp as soon as `chat.startStream` succeeds, even when delivery later fails. A delivery sends once; another `send` throws `StreamingMessage.Delivery.AlreadyUsed` - #274
* Added an optional logger to streaming delivery and a warning when best-effort cleanup fails, so apps can diagnose a message left streaming while retaining the original delivery error - #275

### Changed

* **BREAKING**: Raised the minimum to Swift 6.4. Update the Swift toolchain when upgrading - #275
* **BREAKING**: Cancelling the task that calls `streamMessage` no longer sends buffered parts and closing blocks. Requests now honor the cancellation, unsent content is discarded, and a request in progress or a rate-limited request is not resent. Once the message has a `ts`, `streamMessage` attempts one `chat.stopStream` without content, then rethrows the interrupted call's error or `CancellationError`. To finish a reply early with a closing notice and blocks, end the input instead of cancelling the task - #273
* **BREAKING**: The best-effort `chat.stopStream` after a failed streaming call is made once and is no longer retried after `Retry-After` when Slack rate limits it - #273

### Fixed

* A failed closing `chat.stopStream` in `streamMessage` now also triggers the best-effort stop, and the original error is rethrown even when that stop fails - #273

## [2027.1.0-beta.3] - 2026-10-16

This beta adds typed Slack Code channel helpers, top-level message streaming and more resilient streaming and Socket Mode delivery. It builds on beta.1's new Web API and event models and Block Kit additions and beta.2's agent APIs and streaming; APIs may still change before the January 2027 release.

### Summary

* **Slack Code channels.** Typed helpers configure properties, commands and HTML, diff, Block Kit, canvas and pull-request views. The Codex agent demo uses persistent worktrees, restores Codex conversations, uploads files and publishes artifacts with scoped Git permissions and Slack approvals - #255
* **More resilient delivery.** Streaming supports top-level messages, preserves buffered content on local cancellation, bounds request sizes and stops when Slack ends the session. Socket Mode reports connection errors and accepts larger events - #255

> [!WARNING]
> **Upgrading from beta.2:** `BlockActionsPayload.team` is now optional so organization-installed apps can handle button interactions with `team: null`. Use optional chaining or unwrap it before accessing workspace information - #255
>
> Upgrading from earlier versions also requires the migration described in the beta.1 and beta.2 notes below and [Migrating to 2027.1.0](Sources/SlackKit/SlackKit.docc/MigratingTo2027.md).

### Added

* Added typed `CodeChannel` request values and helpers for properties, commands and HTML, diff, Block Kit, canvas and pull-request views, returning Slack warnings and throwing on unsuccessful responses - #255
* `streamMessage` supports top-level replies by omitting `threadTs`, and `StreamingMessage.SessionStopped` lets apps abandon buffered content and retries when Slack ends the session - #255

### Fixed

* **BREAKING**: Accepted `team: null` in Block Kit button interactions from organization-installed apps, allowing approval and other action handlers to run. `BlockActionsPayload.team` is now optional; use optional chaining or unwrap it before accessing workspace information - #255
* Reported Slack's Socket Mode connection error instead of hiding it behind a missing-URL error, restored bot authentication after failed connection requests, and accepted Socket Mode frames up to 1 MiB instead of rejecting large events at 16 KiB - #255
* Cancelled cooperative Sendable streaming inputs immediately on delivery failure, allowing apps to stop idle producers and pending questions - #255
* Preserved unsent streaming content and closing blocks when local cancellation occurs during batching or a rate-limit delay, and bounded aggregate markdown and blocks per streaming request, including final flushes - #255

### Maintenance

* The Codex agent demo creates and reuses Code channels, publishes artifacts and diffs, uploads worktree files into the current channel with image references for Block Kit views, and shares archive summaries with linked origin threads. Persistent Git worktrees and topic branches now restore the same checkout and Codex conversation after restart, validate recovery state, and show repository, branch and checkout context. Scoped Git permissions permit topic commits, with Slack approvals for additional permissions; old independent clones are preserved with migration and cleanup guidance. The demo also restores conversation context, avoids repeated handoffs after naming/setup failures, deduplicates events, interrupts Codex directly on channel-wide Stop even during blocked output, and clears processing status after cleanup while preserving archived sessions - #255

## [2027.1.0-beta.2] - 2026-10-12

This beta expands swift-slack's agent APIs and adds a public message streaming API. It builds on beta.1's new Web API and event models and new Block Kit blocks; APIs may still change before the January 2027 release.

### Summary

* **Agent APIs and events.** Nine `agents.conversations.*` methods manage agent conversation views, canvases, commands and properties. Handlers can receive session stop and title-change events and inspect event installation metadata and retry information - #243, #245, #246
* **Message streaming.** `streamMessage` sends any `AsyncSequence` of markdown, task updates, plans and ordered Block Kit chunks into a thread, with batching, rate-limit retries and closing blocks - #250
* **A working agent example.** `DemoApps/codex-agent` uses the library streaming API and Codex tools to show cards, title sessions, read Slack context and ask users questions through buttons - #248, #249, #250

> [!WARNING]
> **Upgrading from beta.1:** exhaustive `switch` statements over `Event` need `.agentSessionStopped` and `.agentSessionTitleChanged`, or `default` - #245
>
> Upgrading from 2026.x also requires the migration described in the beta.1 notes below and [Migrating to 2027.1.0](Sources/SlackKit/SlackKit.docc/MigratingTo2027.md).

### Added

* Added `streamMessage` under `WebAPI_Chat` to stream any `AsyncSequence` of `StreamingMessage.Part` into a thread, with markdown, task updates, plans and ordered Block Kit chunks, batching, rate-limit retries and closing blocks. The Codex agent demo now uses this library API - #250
* Added `enterpriseId`, `contextTeamId`, `contextEnterpriseId`, `eventContext`, `authorizations` and `isExtSharedChannel` to `EventsApiEnvelope`, so event handlers can tell which organization and installation an event belongs to - #246
* Added `retryNum` and `retryReason` to `SlackApp.EventContext`, filled from Socket Mode envelopes (`retry_attempt`, `retry_reason`, also on `SocketModeMessageEnvelope`) and the HTTP `X-Slack-Retry-Num` and `X-Slack-Retry-Reason` headers, so handlers can skip events Slack redelivered - #246
* Added the nine `agents.conversations.*` Web API methods (`archive`, `create`, `getCanvas`, `listViews`, `removeView`, `setCanvasContent`, `setCommands`, `setProperties` and `setView`) to the `WebAPI_Agents` trait, now that slack-api-ref defines their arguments - #243
* **BREAKING**: Added the `AgentSessionStoppedEvent` and `AgentSessionTitleChangedEvent` events, with `Event` cases `.agentSessionStopped` and `.agentSessionTitleChanged`. Exhaustive `switch` statements over `Event` need the new cases or `default` - #245

### Changed

* Raised the minimum `swift-openapi-runtime` version to 1.13.0, which code from swift-openapi-generator 1.14.0 requires - #241

### Fixed

* Fixed building with the `Events` trait disabled, such as `--disable-default-traits --traits SocketMode`, which failed because event dispatch in the HTTP handler and the Socket Mode receive loop was not guarded by the trait - #247

### Maintenance

* Updated swift-openapi-generator to 1.14.0. `scripts/process_webapi.rb` now reads the types that the generator splits into one file per Swift namespace (`Components`, `Operations`) - #241
* Updated SwiftFormat to 0.63.1 - #242
* Sped up `make generate` from about 125 to about 28 seconds by splitting generated Web API files by API namespace, such as `Operations+AdminConversations.swift`, so SwiftFormat no longer spends most of the run on one 16,000-line file - #242
* CI builds `SlackApp` with `SocketMode` and `HummingbirdHTTPAdapter` but without `Events`, catching code that lacks its trait guard - #247
* Events that java-slack-sdk models but has not recorded can now be generated from the payload their upstream unit test deserializes, copied into `scripts/event_fixtures/` and listed in `scripts/event_fixtures.yml`. Generation fails when a copy drifts from its unit test and once upstream records the event - #245
* Added the `DemoApps/codex-agent` demo, a Slack agent that answers with Codex through swift-codex and streams its replies through the library's `streamMessage` API. Codex tools show cards, title sessions, read the current Slack thread or channel, and ask users questions through buttons; the demo also supports stopping a turn - #248, #249, #250

## [2027.1.0-beta.1] - 2026-10-11

This is the first beta of 2027.1.0, a major release that is worth upgrading to. Web API responses and events are now generated from the model classes of java-slack-sdk, Slack's Java SDK, instead of being inferred from single recorded JSON samples.

**Why a beta?** swift-slack uses calendar versioning, so this release can only be tagged `2027.1.0` in January 2027. The beta makes the new models available now. APIs may still change before `2027.1.0` based on feedback, so please [open an issue](https://github.com/ainame/swift-slack/issues) if something decodes incorrectly or the migration is harder than expected.

### Summary

**Why upgrade**

* **Decoding you can rely on.** Every generated response and event type decodes java-slack-sdk's recorded payloads (268 responses and 91 events), and CI checks it on every change. The decoding failures of 2026.x, such as `bots.info`, Slack Lists rows and `File` image sizes, are fixed.
* **Complete models.** Types declare every field java-slack-sdk knows, adding 469 properties across the Web API responses, including `ResponseMetadata.nextCursor` for cursor pagination.
* **New Block Kit blocks and elements.** Cards, carousels, alerts, context actions, workflow buttons and URL inputs are now supported.

**What you need to change**

* **Dependency:** require `from: "2027.1.0-beta.1"`. SwiftPM does not resolve a beta or a 2027 release from a `2026.x` requirement.
* **Imports:** remove the `SlackModels` product and replace `import SlackModels` with `import SlackClient`, or `import SlackKit` in apps. For most bots that call the Web API, read responses through property chains and handle events, this is the only change.
* **Model types spelled out in your code:** some shared models were renamed, and objects declared inside a response or event are now nested types. See [Migrating to 2027.1.0](Sources/SlackKit/SlackKit.docc/MigratingTo2027.md).
* **Removed APIs:** use `onAction(_:blockId:handler:)` instead of `onBlockAction(_:handler:)`, `payload.blockActions` instead of `payload.actions`, and `ack(responseAction: .clear)` instead of `ack(responseAction: .clear, view:)`.
* **Exhaustive `switch` statements** over `Block`, `View` or the Block Kit element enums need `.unknown` and the new cases, or `default`.

**What stays the same:** requests, method names, response and event type names, `Event` cases, and typed handlers such as `router.onEvent(AppMentionEvent.self)`.

### Added

* Added Block Kit types `AlertBlock`, `CardBlock`, `CarouselBlock`, `ContextActionsBlock`, `FeedbackButtonsElement`, `IconButtonElement`, `URLInputElement`, `WorkflowButtonElement` and `FeedbackButtonObject`, with matching enum cases, plus `MultiStaticSelectElement.optionGroups` and `TimePickerElement.timezone` - #230

### Changed

* **BREAKING**: Web API response and event types are now generated from upstream java-slack-sdk model classes. They declare every field java-slack-sdk knows, adding 469 top-level properties across the 268 responses, and every property is optional except `ok` on responses and `_type` on events. Objects that java-slack-sdk declares inside a response or event class are now nested `<Property>Payload` types instead of shared models, inferred names map to java-slack-sdk's types (for example `Channel` is now `Conversation`, and `FileElement` and `ItemFile` are now `File`), and memberwise initializer arguments follow java-slack-sdk's field order - #230
* **BREAKING**: `Block`, `View` and the Block Kit element enums gained `.unknown(type:payload:)` and cases for the new blocks and elements, so exhaustive `switch` statements need new cases or `default`. `MultiStaticSelectElement.options` is now optional - #230

### Removed

* **BREAKING**: Removed the `SlackModels` module. Shared models such as `User`, `Message`, `File` and `Conversation` are now `Components.Schemas` types in `SlackClient` with top-level aliases of the same name. Drop the `SlackModels` product and replace `import SlackModels` with `import SlackClient`, or `import SlackKit` in apps - #230
* **BREAKING**: Removed `Router.onBlockAction(_:handler:)`, which matched the containing view's `callback_id` instead of the element's `action_id`. Use `onAction(_:blockId:handler:)` for each element, or `onInteractive(_:)` and check `payload.callbackId` for a whole view - #232
* **BREAKING**: Removed `BlockActionsPayload.actions`, which decoded the interacted elements as Block Kit element definitions without their selected values. Use `BlockActionsPayload.blockActions` - #232
* **BREAKING**: Removed the misspelled `BlockActionsPaylaod` typealias and `Router.onGlboalShortcut(_:handler:)`. Use `BlockActionsPayload` and `onGlobalShortcut(_:handler:)` - #232
* **BREAKING**: Removed `Ack.ResponseAction.clear`, so `ack(responseAction: .clear, view:)` no longer compiles. Use `ack(responseAction: .clear)`, which sends `clear` without a view as Slack documents - #233

### Fixed

* Fixed response decoding failures and dropped fields found by auditing the previous generated types (#177), such as the missing `ResponseMetadata.nextCursor` for cursor pagination, `File` image sizes typed as `String` instead of `Int`, and Slack Lists rows decoded as the stars and pins item - #230
* A block or element type that SlackBlockKit does not model now decodes as `.unknown` instead of failing the whole response or event - #230
* `ConversationFilterObject`, `TriggerObject` and `DispatchActionConfigurationObject` now encode and decode Slack's snake_case keys; Slack ignored the keys of filters that apps built before - #230

### Maintenance

* Web API and event schemas are generated from java-slack-sdk's Java sources, parsed with tree-sitter, and a method or event is generated only when java-slack-sdk has a recorded fixture for it. `make check-fixtures` decodes every fixture with the generated types and runs in CI. Node.js and quicktype are no longer needed; run `bundle install` before `make generate` - #230
* Added a `Gemfile` that pins json 2.19.1 or later for the generator scripts, which now run through `bundle exec`, because Ruby 4.0.7's bundled json 2.18.0 has generator GC bugs that intermittently failed script tests on Linux. Run `bundle install` before generating - #172
* Fixed `make generate` and `make test-scripts` failing with `Encoding::InvalidByteSequenceError` in shells without a UTF-8 locale; the generator scripts now read sources as UTF-8 - #176

## [2026.10.2] - 2026-10-08

This release focuses on the `SlackApp` router and modals. Handlers now match Slack interactions the way Bolt does, external select menus are supported, and fixes stop interactions from silently failing in Socket Mode. Modals can be updated with `view.hash`, closed with `ack(responseAction: .clear)`, and updated from a view Slack sent. The README and DocC guides were rewritten so their examples compile, with a new guide to choosing between `action_id` and `callback_id`. The release has a few small breaking changes, listed in the WARNING below.

> [!IMPORTANT]
> **`Router.onBlockAction(_:handler:)` never matched buttons or other elements in messages, and it is now deprecated.** It matched the containing view's `callback_id` instead of the element's `action_id`, so it worked only by coincidence in modals and App Home. Use the new `Router.onAction(_:blockId:handler:)`, which matches `action_id` like Bolt's `app.action(...)` and handles messages, modals, and App Home. Read selected values from the new `BlockActionsPayload.blockActions` instead of the deprecated `actions` - #155
>
> **Socket Mode apps should upgrade.** Before this release, a single message that failed to decode closed the Socket Mode connection and made `SlackApp.run()` throw. A message containing an unmodeled block type was enough to trigger this. Also, `block_actions` from checkboxes, radio buttons, overflow menus, multi-static selects, and dispatch-enabled text inputs failed to decode, so no handler ran. Unmatched interactive requests were also left unacknowledged, so Slack showed the user an error. All three are fixed - #155, #159

> [!WARNING]
> **This release includes small breaking changes.** Most apps need no changes or only a few lines; details are under Changed below.
>
> * `InteractivePayload` has a new `.blockSuggestion` case. Exhaustive `switch` statements over it need a new case - #165
> * `Router.onView(_:handler:)` is now a fallback. `onViewSubmission(_:handler:)` and `onViewClosed(_:handler:)` take precedence for their payload types regardless of registration order - #161
> * Some Block Kit DSL result builders (`ContextElementBuilder`, `OptionGroupBuilder`, the `RichText*Builder` types, and `MarkdownBuilder`) now build arrays from each expression. This affects only custom `buildExpression` overloads and direct calls to their `build*` methods - #151
> * `ModalView` and `HomeTabView` no longer encode `id`, `state`, and `hash`, which Slack rejects inside a view. This is a fix: a view built from a decoded one, such as `payload.view`, can now be sent back to Slack instead of failing with `invalid_arguments`. It affects only apps that store encoded views and read those fields back - #169
> * `Ack.ResponseAction.clear` is deprecated. `ack(responseAction: .clear, view:)` still compiles with a warning; use `ack(responseAction: .clear)` - #169
> * Fixed the typo in `BlockActionsPaylaod`; the type is now `BlockActionsPayload`. The misspelled name remains as a deprecated typealias, so existing code still compiles with a warning - #155

### Added

* Added `Router.onAction(_:blockId:handler:)`, which matches the interacted element's `action_id`, and its `block_id` when given, like Bolt's `app.action(...)`. Unlike `onBlockAction`, it handles elements in messages as well as in modals and App Home - #155
* Added `BlockActionsPayload.blockActions`, following java-slack-sdk's `BlockActionPayload.Action`, with each action's `actionId`, `blockId`, `actionTs`, and selected values such as `value`, `selectedOption`, `selectedOptions`, `selectedUser`, `selectedDate`, `selectedDateTime`, and `richTextValue`, and `BlockActionsPayload.containsAction(_:blockId:)` - #155
* Added `Router.onBlockSuggestion(_:blockId:handler:)` and `BlockSuggestionPayload` to serve external select menus, like Bolt's `app.options(...)` and `app.blockSuggestion(...)`. Handlers match the menu's `action_id`, and its `block_id` when given, and respond with the new `ack(options:)` or `ack(optionGroups:)` in HTTP mode and Socket Mode - #165
* Added `View.hash`, and `hash` on swift-slack's `ModalView` and `HomeTabView`, decoded from the view in `block_actions` and `view_submission` payloads, so apps can pass it as the `hash` argument of `views.update` to reject an update when the view changed, like java-slack-sdk's `View.hash` - #169
* Added `ack(responseAction: .clear)` to close every view in the modal stack from a `view_submission` handler, like Bolt's `ack({ response_action: "clear" })`. Previously `clear` could be sent only with a view through `ack(responseAction:view:)`, which Slack doesn't document - #169
* Added optional `recordChannel`, `codeChannel`, and `agentSession` fields to swift-slack's conversation `Properties`, with `RecordChannel`, `CodeChannel`, and `AgentSession` models matching java-slack-sdk payloads - #149
* Added a `SlackApp` DocC guide on choosing between `action_id` and `callback_id`: which identifier each `Router` method matches, updating a modal from a button with `views.update`, and moving between modal steps - #169

### Changed

* **BREAKING**: Changed `block_suggestion` requests to decode as the new `InteractivePayload.blockSuggestion` case instead of `.unsupported("block_suggestion")`. Exhaustive `switch` statements over `InteractivePayload` need a `.blockSuggestion` case - #165
* **BREAKING**: Changed `Router.onView(_:handler:)` into a fallback for its `callback_id`: `onViewSubmission(_:handler:)` and `onViewClosed(_:handler:)` now take precedence for their payload types regardless of registration order, and `onView` handles only the payload types they leave unregistered. Previously, the last registration for a `callback_id` replaced the others. If an app relied on a later `onView` replacing a type-specific handler, remove that handler - #161
* **BREAKING**: Changed `ContextElementBuilder`, `OptionGroupBuilder`, `RichTextElementBuilder`, `RichTextSectionBuilder`, `RichTextContentBuilder`, and `MarkdownBuilder` to build arrays from each expression. Custom `buildExpression` overloads added to these builders must now return an array, such as `[ContextElementType]` or `[String]`, and direct calls to their `build*` methods must pass and expect arrays - #151
* **BREAKING**: Changed `ModalView` and `HomeTabView` to decode `id`, `state`, and `hash` without encoding them, so a view built from a decoded one can be sent back to Slack, as described under Fixed. Encoding a `View`, including inside `views.*` responses, no longer writes these fields: JSON an app stores doesn't round-trip them, and a decoded view no longer equals itself after an encode and decode. Store `view.id` and `view.hash` separately if you need them later - #169
* Changed requests that no handler matches to log a warning naming the request type and its command, `action_id`, `callback_id`, or event type, in both HTTP mode and Socket Mode. Previously HTTP mode logged nothing, and Socket Mode logged at info level without the type or ID. HTTP mode still returns 200, and Socket Mode still sends an empty acknowledgement - #163
* Rewrote the README around a runnable Socket Mode bot and an end-to-end `/echo` quick start, and reorganized the DocC catalogs: a `SlackClient` Getting Started that reads Web API responses, the Block Kit example gallery moved to `SlackBlockKitDSL`, a single migration guide in the `SlackApp` documentation, and `SlackKit` added to the Swift Package Index documentation targets - #150

### Deprecated

* Deprecated `Router.onBlockAction(_:handler:)`, which was implemented incorrectly: it does not match Bolt's `app.action(...)`, which matches the element's `action_id`, and matches the containing view's `callback_id` instead, so it never matches elements in messages. Use `onAction(_:blockId:handler:)` for each element, or `onInteractive(_:)` with `payload.callbackId` for a whole view. It will be removed in a 2027 release - #155
* Deprecated `BlockActionsPayload.actions`, which returns Block Kit element definitions without `block_id` or selected values, in favor of `blockActions`. It will be removed in a 2027 release - #155
* Deprecated `Ack.ResponseAction.clear`, which sent `clear` with a view through `ack(responseAction:view:)`, although Slack documents `clear` without one. Use `ack(responseAction: .clear)`. It will be removed in a 2027 release - #169
* Deprecated the misspelled `BlockActionsPaylaod` after fixing the typo in the type's name to `BlockActionsPayload`. The misspelled name remains as a typealias with a fix-it and will be removed in a 2027 release - #155

### Fixed

* Fixed Socket Mode closing the connection and making `SlackApp.run()` throw when one message failed to decode, such as a message event containing a block type swift-slack does not model. The error is now logged and the app keeps reading messages, as in HTTP mode. Events API envelopes that fail to decode are acknowledged so Slack does not retry them; interactive requests and slash commands are not, so Slack shows the user an error instead of, for example, closing a submitted modal - #159
* Fixed `block_actions` requests that failed to decode, so no handler ran, when the action came from checkboxes, radio buttons, overflow menus, or multi-static selects, which Slack sends without the element's `options`, or from element types swift-slack did not model, such as dispatch-enabled text inputs. The deprecated `actions` now skips those elements - #155
* Fixed Socket Mode leaving interactive requests and slash commands unacknowledged when no handler matched, which made Slack show the user an error; they now receive an empty acknowledgement, as in HTTP mode - #155
* Fixed view handlers that replaced each other for the same `callback_id` without a warning. The remaining handler received both `view_submission` and `view_closed` but acknowledged only its own type, while the router reported the other type as handled, so HTTP mode returned 500, Socket Mode never acknowledged it, and Slack showed the user an error. This happened with `onViewSubmission(_:handler:)` and `onViewClosed(_:handler:)` in either order, and with `onView(_:handler:)` followed by either one. Both type-specific handlers can now be registered for one `callback_id`, like Bolt for Java's `viewSubmission` and `viewClosed` and Bolt for Python's `view_submission` and `view_closed`; `onView` handles the remaining type, and a view payload with no handler for its type goes to `onInteractive(_:)` or receives an empty acknowledgement - #161
* Fixed sending a view built from a decoded one, such as `payload.view`, back to Slack, which failed with `invalid_arguments`. Slack rejects `id`, `state`, and `hash` inside the `view` argument, and swift-slack's `ModalView` and `HomeTabView` encoded the decoded `id` and `state`. This was confirmed with `views.update`; the other `views.*` methods and `ack(responseAction:view:)` take the same view definition - #169
* Fixed swift-slack conversation response decoding that silently discarded `at_here_restricted`, `at_channel_restricted`, and `channel_workflows` from java-slack-sdk fixtures; exposed them as `atHereRestricted`, `atChannelRestricted`, and `channelWorkflows`, with the `ChannelWorkflow` model - #149
* Fixed `SlackBlockKitDSL` so control flow (`if`, `if let`, `if/else`, `switch`, and `for`) compiles inside `Context`, `RichText`, `RichList`, `RichSection`, `RichQuote`, `RichPreformatted`, and `StaticSelect` option groups - #151
* Fixed `Markdown { ... }` emitting a blank line for an `if` whose condition was false or a `for` loop with no iterations - #151
* Fixed README and DocC examples that did not compile against the current API, covering `TextObject(type:text:)` and other initializer argument orders, `Text.type(_:)`, `Modal(title:)`, `OptionGroup(label:)`, `context.say(text:channel:)`, `context.respond(to:)`, and missing imports; handler examples now call the Web API through `context.client`, and modal examples set the block IDs their submission handlers read - #150
* Fixed DocC guides that listed 18 of the 33 `WebAPI_*` traits, pinned installation to 0.5.1, and misattributed swift-slack's upstream sources; the Traits guide now lists every trait and explains default and `.defaults` trait selection - #150

### Maintenance

* Moved CI to `ubuntu-26.04` ahead of the `ubuntu-latest` migration, installed the `.swift-version` toolchain through swiftly instead of using the runner image's preinstalled Swift, and keyed Swift build caches by runner image - #162
* Simplified swift-slack handwritten model overrides by discovering source files and sharing extraction logic - #149
* Moved scheduled upstream schema review to the `slack-upstream-sync` Codex skill, covering generated and handwritten models, and retained Schema Update as a manual Actions fallback - #148
* Removed `CLAUDE.md` and moved agent skills from `.codex/skills` to `.agents/skills`, so Claude Code and Codex share `AGENTS.md` and one skills directory, with `.claude/skills` linking to it - #147
* Required PRs to add their changes to the `Unreleased` section of `CHANGELOG.md` - #147
* Trimmed `AGENTS.md` to the rules and constraints agents cannot learn from the code, removing module, layout, trait, runtime, and command listings that duplicated the repository - #147
* Made `scripts/release.rb` use the version's `CHANGELOG.md` section as the draft release notes instead of merged PR titles, and stop before tagging when that section is missing - #147

## [2026.10.1] - 2026-10-01

This is a follow-up to 2026.10.0, which stopped tracking `Package.resolved`. It moves development-only tools out of the root package manifest, so resolving swift-slack no longer pulls them into client dependency graphs.

### Changed

* Moved swift-openapi-generator out of the package manifest into a nested `Tools` package that pins it at 1.11.0 with a committed `Package.resolved`, so `make generate` reproduces the checked-in code now that the root lockfile is untracked - #143
* Moved the SwiftFormat binary target and formatting plugin into the `Tools` package, so clients no longer download the SwiftFormat artifact bundle when resolving swift-slack - #143

## [2026.10.0] - 2026-10-01

> [!IMPORTANT]
> **The `usergroups.*`, `admin.usergroups.*`, and `admin.workflows.*` Web API operations have been missing from every release since the initial 0.0.1.** The generator's exclusion list used unanchored patterns, so `/groups\./`, meant for the legacy `groups.*` API, also matched `usergroups.*` and `admin.usergroups.*`, and `/workflows\./` also matched `admin.workflows.*` and `functions.workflows.*`. This release fixes the patterns. The affected methods that have a java-slack-sdk fixture are generated for the first time, with the `WebAPI_Usergroups` trait: all 7 `usergroups.*`, 4 of 5 `admin.usergroups.*`, and 5 of 7 `admin.workflows.*` operations. The others, including `functions.workflows.*`, have no fixture yet - #140

> [!WARNING]
> **If you adopted 2026.9.0 or 2026.9.1, this release removes 17 Web API operations you may be using.** Those releases shipped operations for methods that java-slack-sdk has no response fixture for. Their response types were either reduced to `ok` only (#121) or inferred from slack-api-ref documentation examples (#135), not from real responses. Shipping them was a mistake. From this release, Web API coverage is aligned with the official [java-slack-sdk](https://github.com/slackapi/java-slack-sdk): a method is generated only when that SDK supports it with a recorded response. The removed operations are listed under Changed below. If you call any of them, stay on 2026.9.1 or call the Slack method with your own HTTP request until they return.

### Added

* Added generated `calls.*`, `workflows.featured.*`, and `api.test` Web API operations, which were previously excluded on purpose but are current APIs, with new `WebAPI_Calls`, `WebAPI_Workflows`, and `WebAPI_Api` traits - #140
* Added hand-written `Call`, `CallParticipant`, `APITestArgs`, `AppWorkflow`, `AppIcons`, and `WorkflowCollaboratorError` models, following java-slack-sdk, for `calls.*`, `api.test`, `admin.workflows.search`, and `admin.workflows.collaborators.*` responses - #140
* Reported Web API methods skipped during generation as warnings, aggregated into one GitHub Actions annotation and the job summary - #140

### Changed

* Updated the development Swift toolchain to `6.4.0` and stopped tracking `Package.resolved` so development resolves dependencies from the package manifest - #141
* **BREAKING**: Removed 17 Web API operations that 2026.9.0 and 2026.9.1 shipped by mistake without a java-slack-sdk response fixture. Operations are now generated only for methods with a fixture, and these return once java-slack-sdk adds fixtures for them - #140
  * `admin.apps.mcp.servers.list`
  * `admin.apps.mcp.servers.permissions.list`
  * `admin.apps.mcp.servers.permissions.set`
  * `admin.apps.permissions.add`
  * `admin.apps.permissions.list`
  * `admin.apps.permissions.remove`
  * `admin.apps.permissions.set`
  * `admin.audit.anomaly.allow.getItem`
  * `admin.audit.anomaly.allow.updateItem`
  * `admin.conversations.bulkSetProperties`
  * `admin.conversations.linkObjects`
  * `admin.conversations.unlinkObjects`
  * `apps.auth.external.delete`
  * `apps.managed.permissions.set`
  * `assistant.search.context`
  * `entity.acknowledgeCommentAction`
  * `entity.presentComments`

### Fixed

* Declared `SlackApp`'s NIO product dependencies explicitly to fix Socket Mode compilation after fresh dependency resolution - #141
* Added the missing `userCount`, `deletedBy`, and `autoType` fields to `Usergroup`, which is now hand-written following java-slack-sdk. Its generated model kept only the fields of one fixture - #140
* Fixed the unanchored Web API exclusion list patterns that dropped the `usergroups.*`, `admin.usergroups.*`, and `admin.workflows.*` operations since 0.0.1, as described above - #140

## [2026.9.1] - 2026-09-27

### Added

* Added container and task-card Block Kit models, URL source elements, Slack icons, and DSL support for nested container blocks - #135

### Changed

* **BREAKING**: Added container and task-card cases to `Block`, requiring updates to exhaustive switches, and removed `isEmbeddedPreviewEnabled` from `admin.apps.config.set` to match the upstream schema - #135
* Updated Slack schemas and streaming API descriptions - #135
* Updated the Ruby toolchain to `4.0.7` - #136

### Fixed

* Restored `admin.apps.permissions.remove` and `admin.apps.permissions.set` generation with channel restriction fields after upstream response examples changed - #135
* Made Web API generation support multiple response samples and reject invalid reviewed examples, and installed locked generator dependencies before CI script tests - #135

## [2026.9.0] - 2026-09-03

### Added

* Added generated Web API operations for methods without response examples, including new Admin, Apps, Assistant, and Entity coverage - #121
* Expanded generated Web API and shared model coverage from the latest Slack schemas - #127, #129
* Added generated Agents and Blocks Web API groups and traits - #133

### Changed

* Made schema generation reproducible with a locked quicktype toolchain, fail-fast processing, bounded concurrency, generated-tree PR gating, and required script tests - #123
* Updated the Ruby toolchain to `4.0.6` and quicktype to v26 - #122, #125, #126
* Updated the GitHub Actions Node setup action to v7 - #124

### Fixed

* Fixed MCP response component naming during Web API schema generation - #128
* Made Web API group discovery use vendored schema metadata and fail generation instead of emitting an unknown group - #131
* Preserved canonical OAuth and OpenID group names so their generated components use active traits - #132

## [2026.7.0] - 2026-07-02

### Added

* Updated Slack API schemas with newly generated Web API operations and shared model coverage - #112, #113, #115, #118

### Changed

* Adopted calendar versioning in the form `YYYY.M.PATCH`, starting with this release - #119
* Updated README package-version examples for the `2026.7.0` release - #119
* Updated the Ruby toolchain reference to `4.0.5` - #111
* Tightened the release workflow guidance to keep tag and GitHub release publication on merged `main` commits and prefer GitHub-native PR references in changelog entries - #119, #120
* Updated GitHub Actions checkout and cache actions - #114, #116
* Updated GitHub Actions Swiftly setup and refreshed the apt index before Swiftly installation - #118

### Fixed

* Fixed generated channel priority property typing - #117
* Fixed Web API trait template generation and indentation - #118
* Removed stale generated schema output from the generation pipeline - #118

## [0.11.0] - 2026-05-19

### Added

* Updated Slack API schemas with newly generated Web API operations for Bookmarks, Chat, Conversations, and OpenID API surfaces - [#110](https://github.com/ainame/swift-slack/pull/110)

### Changed

* Updated the Ruby toolchain reference to `4.0.4` - [#106](https://github.com/ainame/swift-slack/pull/106)
* Updated README package-version examples for the `0.11.0` release.

### Fixed

* Fixed SwiftFormat processing for the generated Web API protocol by preserving formatter-disable directives around `APIProtocol.swift` - [#107](https://github.com/ainame/swift-slack/pull/107), [#108](https://github.com/ainame/swift-slack/pull/108), [#109](https://github.com/ainame/swift-slack/pull/109)

## [0.10.0] - 2026-05-08

### Added

* Updated Slack API schemas with newly generated Web API operations for Admin, Apps, Assistant, and Chat API surfaces - [#102](https://github.com/ainame/swift-slack/pull/102), [#105](https://github.com/ainame/swift-slack/pull/105)
* Expanded generated Slack component and shared model coverage across Admin, Apps, Bots, Conversations, DND, Files, Reactions, Team, Users, and shared model types - [#104](https://github.com/ainame/swift-slack/pull/104)

### Changed

* Cleaned up the DeepL translator demo, including shortcut-flow documentation, default-language handling in the translation modal, and unused code removal - [#99](https://github.com/ainame/swift-slack/pull/99)
* Updated the SwiftFormat binary target to `0.61.0` and refreshed the demo formatting produced by that toolchain - [#100](https://github.com/ainame/swift-slack/pull/100)
* Updated the DocC publishing workflow to `actions/upload-pages-artifact@v5` - [#101](https://github.com/ainame/swift-slack/pull/101)
* Updated the Ruby toolchain reference to `4.0.3` - [#103](https://github.com/ainame/swift-slack/pull/103)
* Updated README package-version examples for the previous release cycle - [#96](https://github.com/ainame/swift-slack/pull/96)

### Fixed

* Fixed Renovate updates for the SwiftFormat binary target by using release-attachment metadata for checksum replacement and removing the post-upgrade checksum script - [#97](https://github.com/ainame/swift-slack/pull/97)
* Fixed Renovate SwiftFormat replacement formatting so version and checksum updates do not capture extra newlines in `Package.swift` - [#98](https://github.com/ainame/swift-slack/pull/98)

## [0.9.0] - 2026-04-01

### Added

* Added explicit support in `HummingbirdAdapter` for Slack interactive requests via `/slack/interactive-endpoint` - #94

### Changed

* **BREAKING**: Replaced the public `HTTPServerRequest` and `HTTPServerResponse` wrapper types with an `HTTPTypes`-based `HTTPServerHandler` API, giving `HTTPServerAdapter` implementations direct access to the incoming `HTTPRequest` and request body - #94
* Simplified the `SlackApp` HTTP runtime and Hummingbird integration, including a plain `/healthz` response, while allowing adapters to handle Slack web requests at whichever request path they choose - #94
* Updated the `DemoApps/deepl-translator` example to switch between Socket Mode and Hummingbird HTTP via traits, add message shortcut replies, and load configuration via `swift-configuration` - #94
* Added Renovate support for the SwiftFormat binary target, including checksum refresh automation for version bumps - #93

## [0.8.0] - 2026-03-31

### Changed

* Moved the standalone examples package under `DemoApps/Examples` and updated local package references and docs to match - #88
* Documented `HTTPServerAdapter` as a supported public extension point and added coverage for custom HTTP server adapters.
* Reorganized the `SlackApp` target so HTTP support lives under `Sources/SlackApp/HTTP/` and Socket Mode support lives under `Sources/SlackApp/SocketMode/`.
* Moved the `Say` and `Respond` runtime helpers from `SlackClient` into `SlackApp`.
* Moved inbound request envelopes and interaction payload types from `SlackClient` into `SlackApp`.
* Moved generated Events API payload types from `SlackClient` into `SlackApp` and updated docs, tests, and generation outputs to match the new module boundary.
* Split DocC content so `SlackClient.docc` stays focused on the Web API client while `SlackApp.docc` owns Socket Mode and runtime-oriented examples.
* Added `.ruby-version` support to the schema update workflow - #91
* Updated Slack API schemas - #92

### Fixed

* Fixed the schema generation helper queue population in `scripts/lib/helpers.rb`.

## [0.7.0] - 2026-03-30

### Changed

* Updated `apple/swift-crypto` to `4.3.0`.
* Preserved SwiftPM dependency ranges in Renovate updates - #85
* Updated the GitHub Pages deployment workflow to `actions/deploy-pages@v5` - #73
* Enabled DocC generation for `SlackApp` so its symbols are included in the published documentation site - #86
* Made the built-in `HummingbirdAdapter` integration opt-in via the `HummingbirdHTTPAdapter` package trait and updated the README to document HTTP setup - #87
* Fixed the DocC publishing script used by the documentation workflow.

## [0.6.0] - 2026-03-29

### Added

* Added a shared app runtime with `SlackApp`, `Router`, transport-neutral `Ack`, `Slack.Configuration`, HTTP request handling, and optional Hummingbird integration.
* Added app runtime coverage for shared router dispatch and HTTP request handling.
* Added migration documentation at `MIGRATING_TO_SLACKAPP.md`.
* Added a new `SlackKit` umbrella product that re-exports `SlackApp`, `SlackClient`, and `SlackBlockKit` for normal app-authoring workflows.

### Changed

* **BREAKING**: Split the app runtime out of `SlackClient` into a new `SlackApp` product.
* Moved Socket Mode, HTTP request handling, routing, acknowledgements, and the existing Hummingbird integration into `SlackApp`.
* Updated examples, README, migration notes, and DocC guides to make `SlackKit` the primary app-authoring entry point while keeping `SlackApp` as the lower-level runtime module.
* Updated `DemoApps/deepl-translator` to use the current `SlackApp` runtime flow and removed obsolete package dependencies.
* Simplified `DemoApps/Examples/Sources/blockActionsMessageContainer` to use `SlackApp` setup via the `preparing` hook and typed Block Kit-based unfurl payload construction.

## [0.5.1] - 2026-03-23

### Added

* Added top-level third-party attribution notices for vendored generation inputs - #68

### Changed

* Renamed the vendored upstream submodule directory from `.dependencies/` to `vendor/` and updated generation scripts and documentation accordingly - #67
* Updated `apple/swift-openapi-generator` to `1.11.0` - #70
* Updated Ruby toolchain references to `4.0.2` - #69

### Fixed

* Fixed form-encoded Web API payload escaping so typed Block Kit requests preserve reserved characters correctly - #71

## [0.5.0] - 2026-03-11

### Added

* Added missing attributes for Slack interaction payloads:
  * `block_actions` now includes function metadata and interactivity fields from Slack's current payload shape.
  * `view_submission` and `view_closed` now include the missing function-related attributes.

### Changed

* Updated Slack API schemas to the latest upstream snapshots - #64, #65
* Updated `apple/swift-openapi-runtime` to `1.11.0` - #62
* Updated `hummingbird-project/swift-websocket` to `1.5.0` - #63

## [0.4.0] - 2026-02-22

### Changed

* Refactored interaction `container` modeling to a typed enum in `SlackModels.Container` - #60

### Fixed

* Fixed `block_actions` decoding for message-container payloads by allowing payloads without `view` - #60

## [0.3.0] - 2026-02-16

### Fixed

* Fixed schema mapping mismatch for user-shaped `profile` fields (issue [#42](https://github.com/ainame/swift-slack/issues/42)).
  * `User.profile`, `Member.profile`, `InvitingUser.profile`, and `TingUser.profile` now map to `UserProfile` instead of `Profile`.
  * Expanded `UserProfile` with missing properties from Slack user profile payloads (status metadata, normalized names, profile fields, additional image sizes, and app/bot metadata).
  * `TeamProfileGetResponse.profile` now maps to `TeamProfile` to reflect `team.profile.get` payload shape (`fields` / `sections`) instead of image-only `Profile`.
  * Updated generation pipeline to apply context-aware profile remapping while keeping `UserProfile` and `TeamProfile` as manually maintained models.

## [0.2.0] - 2025-08-17

### Added

* Minimum DocC documentation support https://ainame.github.io/swift-slack/documentation
* Schema update https://github.com/ainame/swift-slack/pull/33

### Fixed

* Schema update automation issue was resolved https://github.com/ainame/swift-slack/commit/44966ba5be88fe6df115d42f229bd04e9153f472
   * SwiftFormat got bug fixes around trailing commas and that helps us get consistently formatted code in schema updates


## [0.1.2] - 2025-06-28

### 🐛 Fixed
- **Item.ts Property**: Added optional `ts` property to `Item` model for reaction event compatibility
  - Fixed DeepL translator demo app where `item.ts` was accessed but didn't exist
  - `Item` now has `public var ts: Swift.String?` to support both reaction events and other APIs
  - Maintains type safety by keeping `ts` optional since it's not present in all contexts

### ✨ Added
- **Form-Encoding Middleware**: Automatic JSON to form-urlencoded conversion for Slack API compatibility
  - `FormEncodingMiddleware` installed by default in `SlackClient`
  - Transparent handling of Slack's POST + `application/x-www-form-urlencoded` requirement
  - Nested objects automatically serialized as JSON strings in form data
- **swift-dotenv Integration**: Environment variable management for DeepL translator demo
  - Added swift-dotenv dependency for cleaner configuration management
  - Removed ProcessInfo fallbacks in favor of explicit environment variable loading

### 🔧 Enhanced
- **Code Generation Pipeline**: Improved schema generation with `ItemTsOptionalAdder` visitor
  - Automatically adds optional `ts` property to Item schema during generation
  - Ensures consistency across WebAPI and Events API usage
- **Documentation**: Updated README with form-encoding workaround explanation
  - Honest documentation of temporary workaround nature
  - Technical notes section explaining design decisions

### 📋 Technical Notes
- Form-encoding middleware addresses swift-openapi-generator limitation with nested form data
- This is a workaround solution that may be updated in future versions
- All tests passing with new middleware and model changes

## [0.1.1] - 2025-06-28

### 🐛 Fixed
- **Slack API Compatibility**: Resolved `conversations.replies` "invalid_arguments" errors
  - Root cause: Slack APIs expect POST + `application/x-www-form-urlencoded`, not `application/json`
  - swift-openapi-generator doesn't support nested containers with form-urlencoded
- **Modal View Protocol**: Fixed `callbackId` optionality mismatch between protocol and implementation
- **Test Suite**: Disabled WebSocket-dependent test that required mocking infrastructure

### ✨ Added
- **FormEncodingMiddleware**: Automatic request transformation for Slack API compatibility
  - Converts POST + JSON requests to POST + form-urlencoded automatically
  - Handles nested objects by serializing them as JSON strings in form fields
  - Installed by default in SlackClient for transparent operation

### 🔧 Enhanced
- **DeepL Translator Demo**: Improved error handling and API compatibility
  - Fixed reaction event handling with proper `conversations.replies` usage
  - Enhanced duplicate translation detection logic
  - Better fallback handling for non-threaded messages

## [0.1.0] - 2025-06-23

### 🚨 Breaking Changes
- **BREAKING**: Socket Mode interactive handlers now require explicit acknowledgment
  - Removed auto-acknowledgment for interactive handlers (global shortcuts, view submissions, slash commands, block actions, message shortcuts)
  - All interactive handlers must now call `try await context.ack()`
  - Event API handlers remain unchanged (no acknowledgment required)
  - **Migration**: Add `try await context.ack()` at the start of your interactive handlers

### ✨ Added
- **Custom Ack Functionality**: New `Ack` struct with multiple acknowledgment methods
  - `ack()` - Basic acknowledgment
  - `ack(responseAction: .update, view:)` - Update views to keep modals open during processing
  - `ack(errors: [String: String])` - Send validation errors back to forms
  - Support for response actions: `.update`, `.push`, `.clear`
- **StateValuesObject**: New form value extraction system for SlackBlockKit
  - Subscript access: `payload.view.state?["blockId", "actionId"]?.value`
  - Support for `selectedOption`, `selectedOptions`, `selectedDate`, etc.
  - Computed `state` property on `View` enum for easy access
  - Comprehensive unit tests for JSON decoding scenarios
- **DeepL Translator Demo App**: Complete real-world Slack bot implementation
  - Global shortcut and reaction-based translation features
  - Modal UI with form handling and loading states
  - Demonstrates proper custom Ack usage patterns
  - DeepL API integration with shared HTTPClient

### 🐛 Fixed
- Added missing `ts` field to `Item` struct for reaction events
- Fixed reaction event handling for proper `conversations.replies` API usage

### 📚 Documentation
- **Enhanced README**: Comprehensive Socket Mode acknowledgment documentation
- Added practical examples for form validation, loading states, and error handling
- Updated all Socket Mode code examples to demonstrate proper `ack()` usage
- Concrete type examples instead of generic placeholders

### 🔧 Changed
- Updated all examples to use explicit acknowledgment patterns
- Enhanced `SlackModalView` to require non-optional `callbackId`
- Improved error handling patterns throughout Socket Mode handlers

## [0.0.5] - 2025-01-06

### Changed
- **BREAKING**: Renamed `SocketModeMessageRouter` to `SocketModeRouter` for brevity and consistency
  - Class renamed from `SocketModeMessageRouter` to `SocketModeRouter`
  - Method renamed from `addSocketModeMessageRouter(_:)` to `addSocketModeRouter(_:)`
  - All related type references updated accordingly
- Updated Slack API schemas to latest version
- Improved schema update workflow to only detect changes in Generated directories

### Documentation
- Added BlockKit examples section to README
- Fixed various README formatting issues

## [0.0.4] - 2025-06-01

### Added
- **MarkdownBlock Support**: Full implementation of MarkdownBlock with DSL integration and result builder patterns
- **Enhanced RichText API**: Complete coverage of all 9 Slack RichText element types (text, emoji, link, user, channel, date, broadcast, color, usergroup)
- **DSL Convenience Patterns**: Ergonomic initializers and patterns for common input elements and usage scenarios
- **Comprehensive Examples**: New snippet examples demonstrating MarkdownBlock, RichText features, and DSL convenience patterns
- **Shields.io Badges**: Professional badges in README for Swift version, SPM compatibility, license, releases, documentation, and build status

### Enhanced
- **SlackBlockKitDSL**: Added comprehensive convenience initializers for PlainTextInput, StaticSelect, ChannelsSelect, UsersSelect, and other common elements
- **RichText Elements**: Complete implementation of RichTextColorElement and RichTextUsergroupElement with full encoding/decoding support
- **Result Builders**: Enhanced @RichTextElementBuilder and @RichTextContentBuilder to support all element types
- **Code Examples**: Extensive practical examples showing real-world usage patterns across all new features

### Technical
- **Example Organization**: Better organization of code examples with comprehensive DSL and RichText demonstrations

## [0.0.3] - 2025-05-31

### Added
- Comprehensive regression test suite for SocketModeMessageRouter
- Internal initializers for SocketModeMessageEnvelope and EventsApiEnvelope to support testing

### Fixed
- Event type casting issue in SocketModeMessageRouter.onEvent<T: SlackEvent> method
- Generic type parameter handling that was preventing proper event dispatch

### Technical
- Added test coverage for event dispatch mechanism with actual handler execution validation
- Improved testability of SocketMode components

## [0.0.2] - 2025-05-31

### Added
- Comprehensive SlackBlockKit DSL with SwiftUI-like declarative syntax
- Result builders for clean block construction (@BlockBuilder, @ActionElementBuilder, etc.)
- Smart Section handling that automatically converts single Text to text property
- TextObject conformance to ExpressibleByStringLiteral for cleaner syntax
- @autoclosure modifiers for improved DSL ergonomics

### Changed
- **BREAKING**: Renamed core types for better Swift conventions:
  - `ViewType` → `View`
  - `BlockType` → `Block`
  - `EventType` → `Event`
  - `SocketModeMessageType` → `SocketModeMessage`
- Moved Snippets examples to proper Sources directory structure
- Updated Ruby code generation scripts to use new enum names
- Improved CodingKeys handling throughout codebase for proper snake_case conversion

### Fixed
- Compilation errors in Snippets examples by wrapping types in namespace enums
- Redundant @BlockBuilder usage in DSL implementation
- Demo compilation and runtime issues

### Technical
- Enhanced code generation pipeline for better type safety
- Improved separation of concerns between SlackBlockKit and SlackBlockKitDSL modules
- Better error handling and validation in DSL builders

## [0.0.1] - Initial Release

### Added
- Swift Slack client library with auto-generated WebAPI from OpenAPI specs
- Socket Mode support for real-time events
- 141+ shared model types in separate SlackModels module
- Events API with 96+ event types
- Block Kit UI framework implementation
- Comprehensive Ruby-based code generation pipeline
- Conditional compilation support for modular trait selection
- Examples and documentation

[Unreleased]: https://github.com/ainame/swift-slack/compare/2027.1.0...HEAD
[2027.1.0]: https://github.com/ainame/swift-slack/compare/2026.10.2...2027.1.0
