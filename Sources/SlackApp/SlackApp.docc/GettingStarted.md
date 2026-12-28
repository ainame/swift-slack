# Getting Started

Run a Slack app over Socket Mode or HTTP, and handle its events and interactions.

## Installation

Add swift-slack to your package and depend on the `SlackKit` product, which includes this runtime and the Web API client:

```swift
dependencies: [
    .package(url: "https://github.com/ainame/swift-slack.git", from: "2027.1.0-beta.9"),
],
targets: [
    .executableTarget(
        name: "MySlackApp",
        dependencies: [
            .product(name: "SlackKit", package: "swift-slack"),
        ]
    ),
]
```

The default traits include Socket Mode, Events API payloads, and every Web API group. To serve HTTP requests with Hummingbird, or to compile fewer Web API groups, see the `SlackClient` documentation on traits.

## Socket Mode

The app runs up to 64 handlers concurrently. To change the limit, set `maxConcurrentHandlers` in ``SocketModeConfiguration``, such as `.socketMode(configuration: .init(maxConcurrentHandlers: 200))`. Raise it when handlers run for a long time, for example while they stream a reply from a language model. A handler counts until it returns, even after `ack()`. Work that it starts in a `Task` of its own does not count. The app reserves capacity before acknowledging an Events API envelope and can queue up to 64 acknowledged events while handlers are busy. This queue is in memory, so its events are lost if the process ends. `maxConcurrentHandlers` does not change its size. Interactions and slash commands require a free handler because the handler chooses the acknowledgement. When a request cannot be admitted, the app logs a warning, skips dispatch and leaves it unacknowledged. Slack may retry or show the user an error. The reader continues processing incoming messages without waiting for a handler to finish.

When Slack closes a connection, the app opens the next one without waiting for running handlers, which continue across the reconnection and still count towards the limit. A handler can no longer acknowledge its request once the connection that delivered it has closed. When `run()` is part of a swift-service-lifecycle `ServiceGroup`, a graceful shutdown closes the connection and returns once the running handlers and queued events finish.

When a connection fails, for example because the network is down or Slack is unavailable, the app logs a warning and tries again until it succeeds. It waits up to 1 second at first and doubles the wait up to 30 seconds, or longer if Slack asks for it. The app also pings Slack every 10 seconds and opens a new connection when Slack has not answered by the next ping, so it recovers from a network change that cuts a connection off without closing it. To change the interval, set `pingInterval`, such as `.socketMode(configuration: .init(pingInterval: .seconds(5)))`. A shorter interval notices a lost connection sooner but also drops slow connections more easily. Two kinds of error still stop the app and are thrown from `run()`: an error before the first connection, and one that retrying cannot fix, such as a revoked app-level token. To handle reconnection yourself, set `autoReconnectWhenDisconnected` to `false`.

The 1 MiB limit applies to the complete WebSocket message, including all fragments.

Socket Mode connects to Slack over a WebSocket, so your app doesn't need a public URL. It needs an app-level token with the `connections:write` scope and a bot token. To read them from environment variables or swift-configuration, or to run with `slack run`, see <doc:Configuration>.

```swift
import SlackKit

let router = Router()

// Events are acknowledged automatically
router.onEvent(AppMentionEvent.self) { context, _, event in
    guard let channel = event.channel, let user = event.user else { return }
    try await context.say(text: "Hi <@\(user)>! 👋", channel: channel)
}

// Slash commands must be acknowledged
router.onSlashCommand("/hello") { context, payload in
    try await context.ack()
    try await context.say(text: "Hello, \(payload.userName)!", channel: payload.channelId)
}

let app = SlackApp(
    configuration: .init(appToken: appToken, token: token),
    router: router,
    mode: .socketMode()
)

try await app.run()
```

To use the Web API client before the runtime starts, pass a `preparing` closure:

```swift
try await app.run { slack in
    _ = try await slack.client.authTest()
}
```

## HTTP

An HTTP app receives signed requests from Slack. Enable the `HummingbirdHTTPAdapter` trait, then pass a `HummingbirdAdapter` and your signing secret:

```swift
import SlackKit

let router = Router()
let adapter = HummingbirdAdapter(hostname: "0.0.0.0", port: 8080)

let app = SlackApp(
    configuration: .init(token: token, signingSecret: signingSecret),
    router: router,
    mode: .http(adapter)
)

try await app.run()
```

To use another server framework, implement `HTTPServerAdapter` and pass it to `.http`:

```swift
import SlackKit

struct MyHTTPAdapter: HTTPServerAdapter {
    func run(handler: @escaping HTTPServerHandler) async throws {
        // Convert each incoming request into an HTTPRequest and its body Data,
        // call handler, then write the returned HTTPResponse and body.
    }
}
```

## Handlers and acknowledgements

Slack requires an acknowledgement within three seconds of delivering a request. Otherwise users may see an error or Slack may deliver an event again, even if the work succeeds. The handler can keep working after the acknowledgement, so call `ack()` before starting slow work.

- In Socket Mode, `ack()` writes the acknowledgement to the connection. The runtime acknowledges admitted Events API envelopes before dispatch.
- In HTTP mode, by default, `ack()` makes the response available to the server at once, and the handler continues without waiting for it to be sent. A successful call does not confirm that Slack received it. The runtime responds to Events API requests without waiting for their handlers.

### Handlers in HTTP mode

Handlers run in tasks that belong to the app rather than to the HTTP request, so they continue when the request ends, and task-local values that your server sets for the request don't reach them. The app does not limit how many run at once; limit expensive work yourself.

When the server stops, `run()` returns once the running handlers finish. If a server of your own still passes on events, interactions or slash commands after it stopped, they get a `503` response. By default, an event that was answered but not yet handled is lost if the process ends, because Slack does not deliver it again.

### Respond after the handler finishes

Set `processBeforeResponse` in ``HTTPModeConfiguration`` to run the handler to its end before responding to Slack, like `processBeforeResponse` in Bolt for JavaScript and `process_before_response` in Bolt for Python:

```swift
mode: .http(adapter, configuration: .init(processBeforeResponse: true))
```

Use it when the work has to be done before Slack gets a response:

- The platform suspends the process once it has responded, such as AWS Lambda. You still need an `HTTPServerAdapter` for that platform.
- Slack should deliver an event again if your app could not store it. When a handler throws, Slack gets a `500` response, even if the handler or `onError` called `ack()`.

The whole handler then has to finish within three seconds, including the code after `ack()`. The app does not wait for work that the handler starts in a `Task` of its own. Socket Mode has no such option.

### Choosing a response

- Events API handlers registered with `onEvent` are acknowledged automatically. They receive an `EventContext`, which has no `ack`.
- Slash command, interaction, shortcut, and view handlers receive a `Context` and must call `ack()`. Call it once per request: another call throws and sends nothing.
- View submission handlers can acknowledge with `ack(responseAction:view:)` to update or push a view, `ack(responseAction: .clear)` to close every view in the modal stack, or `ack(errors:)` to show validation errors.
- Block suggestion handlers acknowledge with `ack(options:)` or `ack(optionGroups:)`.
- Registering another handler of the same kind for the same command, callback ID, or event type replaces the earlier one. `onViewSubmission` and `onViewClosed` can share a callback ID, and `onView` handles only the view payload types that have no type-specific handler.
- A request that no handler matches is logged as a warning that names its type and ID, such as the command, `action_id`, or `callback_id`. HTTP mode responds with an empty `200 OK`, and Socket Mode sends an empty acknowledgement.
- To handle those requests yourself instead of logging the warning, register `onUnmatched(_:)`. It receives the `Request` with a `DispatchContext`, and can acknowledge a slash command or interactive request through the `.request` context. If it returns without acknowledging, swift-slack sends the same empty acknowledgement; if it throws, the request fails as it does when any other handler throws. Catch-all handlers registered with `onInteractive` and `onEvent` match first.

Both context types provide `client` for Web API calls, `say` to post a message, `respond` to reply through a response URL, and `logger`.

## Block actions

`onAction(_:blockId:handler:)` matches the `action_id` of the interacted element, like Bolt's `app.action(...)`, for buttons and menus in messages, modals, and App Home. Pass `blockId:` to also require the `block_id`. Each action's ID and selected values are in the payload's `blockActions`.

```swift
router.onAction("approve") { context, payload in
    try await context.ack()
    print(payload.blockActions.first?.value ?? "")
}

router.onAction("approve", blockId: "request_42") { context, payload in
    try await context.ack()
}
```

To handle every action in a view, use `onInteractive(_:)` and check the payload's `callbackId`.

2027.1.0 removed `onBlockAction(_:)`, which matched the containing view's `callback_id` instead of the element's `action_id`, unlike Bolt. Replace it with `onAction(_:blockId:handler:)` for each element, or with `onInteractive(_:)` for a whole view.

## External select menus

An external select menu loads its options from the app. As the user types, Slack sends a `block_suggestion` request, and `onBlockSuggestion(_:blockId:handler:)` matches it by the menu's `action_id`, like Bolt's `app.options(...)`. Respond with `ack(options:)` or `ack(optionGroups:)`; Slack shows at most 100. The text typed so far is in the payload's `value`.

```swift
import SlackBlockKitDSL

// The menu, in a message or view
Input("Assignee") {
    ExternalSelect().actionId("assignee").minQueryLength(1)
}

router.onBlockSuggestion("assignee") { context, payload in
    let matches = people.filter { $0.name.localizedCaseInsensitiveContains(payload.value) }
    try await context.ack(options: matches.prefix(100).map { Option($0.name).value($0.id).render() })
}
```

A suggestion that no `onBlockSuggestion` handler matches goes to `onInteractive(_:)`, or receives an empty acknowledgement and shows no options.

## Events API payload types

With the `Events` trait enabled, `SlackApp` provides typed payloads for Events API events, such as `MessageEvent`, `AppMentionEvent`, and `ReactionAddedEvent`. Register a handler for one event type with `onEvent(_:handler:)`, or receive every event as an `Event` value with `onEvent(_:)`.

## Running with ServiceLifecycle

`SlackApp` conforms to `Service`, so you can run it in a `ServiceGroup` with other services and shut it down gracefully. Add the [swift-service-lifecycle](https://github.com/swift-server/swift-service-lifecycle) package and its `ServiceLifecycle` product to your target:

```swift
import Logging
import ServiceLifecycle
import SlackKit

let app = SlackApp(
    configuration: .init(appToken: appToken, token: token),
    router: router,
    mode: .socketMode()
)

let group = ServiceGroup(
    services: [app],
    gracefulShutdownSignals: [.sigterm, .sigint],
    logger: Logger(label: "MySlackApp")
)

try await group.run()
```
