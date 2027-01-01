# ``SlackKit``

Build Slack apps in Swift with one import.

## Overview

`SlackKit` is the recommended product for app code. It re-exports:

- `SlackApp`, the runtime for Socket Mode and HTTP apps, with routing, acknowledgements, and Events API payload types
- `SlackClient`, the Web API client, along with its shared models such as `User` and `Message`
- `SlackBlockKit`, the Block Kit models for messages, modals, and App Home tabs

```swift
import SlackKit

let router = Router()

router.onSlashCommand("/echo") { context, payload in
    try await context.ack()
    try await context.say(text: "Echo: \(payload.text)", channel: payload.channelId)
}

let app = SlackApp(
    configuration: .init(appToken: appToken, token: token),
    router: router,
    mode: .socketMode()
)

try await app.run()
```

To compose Block Kit with a SwiftUI-style syntax, also add the `SlackBlockKitDSL` product and `import SlackBlockKitDSL`.

Depend on `SlackClient` alone when you only call the Web API, such as from a script or CI job. To post to one channel without a bot token, depend on `SlackWebhook` and use an incoming webhook.

### Next Steps

- ``/SlackApp`` documentation: Getting Started, configuration with environment variables, swift-configuration and the Slack CLI, examples, and the migration guide from 0.5.x
- ``/SlackClient`` documentation: <doc:/SlackClient/GettingStarted> and <doc:/SlackClient/Traits>
- `SlackBlockKitDSL` documentation: the Block Kit DSL guide and examples
- `SlackWebhook` documentation: sending to incoming webhooks

## Topics

### Upgrading

- <doc:MigratingTo2027>
