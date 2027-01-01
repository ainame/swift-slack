# ``SlackWebhook``

Post messages to a Slack channel with only a webhook URL.

## Overview

An [incoming webhook](https://docs.slack.dev/messaging/sending-messages-using-incoming-webhooks/) is a URL that posts messages to one channel. It needs no bot token, which suits scripts, CI jobs and alerts.

`SlackWebhook` depends on neither `SlackClient` nor SwiftNIO, so it builds faster than the full SDK. It re-exports `SlackBlockKit`, so one import covers both sending and Block Kit.

This example reports a finished deploy. It returns when Slack accepts the message:

```swift
import Foundation
import SlackWebhook

let webhook = IncomingWebhookClient(url: webhookURL)

try await webhook.send(
    text: "Deploy finished",
    blocks: [
        .section(SectionBlock(text: TextObject(type: .mrkdwn, text: "*Deploy* finished"))),
    ]
)
```

To compose blocks with result builders, also add the `SlackBlockKitDSL` product and `import SlackBlockKitDSL`.

### Handle a rejected message

When Slack rejects a message, `send` throws an ``IncomingWebhookError`` with the HTTP status and the error text from Slack:

```swift
do {
    try await webhook.send(text: "Deploy finished")
} catch let error as IncomingWebhookError {
    // For example, 404 and "no_team" when the webhook URL is wrong.
    print(error.statusCode, error.message)
}
```

The client does not retry. When Slack rate limits the webhook, ``IncomingWebhookError/retryAfter`` tells how long to wait.

### Choose a transport

The client sends requests with `URLSession` by default. Pass any Swift OpenAPI `ClientTransport` to use another HTTP client, such as [AsyncHTTPClient](https://github.com/swift-server/swift-openapi-async-http-client) on a server:

```swift
import OpenAPIAsyncHTTPClient

let webhook = IncomingWebhookClient(url: webhookURL, transport: AsyncHTTPClientTransport())
```

### What a webhook can't do

Slack fixes the channel, name and icon when it issues the webhook, and doesn't return the timestamp of the message. To choose the channel, or to update or delete a message, use `chat.postMessage` in `SlackClient`.

Webhook triggers of Workflow Builder take a different payload, which this client doesn't send.

## Topics

### Sending messages

- ``IncomingWebhookClient``
- ``IncomingWebhookError``
