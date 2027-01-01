# ``SlackWebhook``

Post messages to a Slack channel with only a webhook URL.

## Overview

An [incoming webhook](https://docs.slack.dev/messaging/sending-messages-using-incoming-webhooks/) is a URL that posts messages to one channel. It needs no bot token, which suits scripts, CI jobs and alerts.

`SlackWebhook` doesn't depend on `SlackClient`. It re-exports `SlackBlockKit`, so you don't import the Block Kit models separately.

You choose the HTTP client by passing a Swift OpenAPI `ClientTransport`. This example uses [AsyncHTTPClient](https://github.com/swift-server/swift-openapi-async-http-client), so add that package's `OpenAPIAsyncHTTPClient` product to your target too. It reports a finished deploy. It returns when Slack accepts the message:

```swift
import Foundation
import OpenAPIAsyncHTTPClient
import SlackWebhook

let webhook = IncomingWebhookClient(url: webhookURL, transport: AsyncHTTPClientTransport())

try await webhook.send(
    text: "Deploy finished",
    blocks: [
        .section(SectionBlock(text: TextObject(type: .mrkdwn, text: "*Deploy* finished"))),
    ]
)
```

To compose blocks with result builders, also add the `SlackBlockKitDSL` product and `import SlackBlockKitDSL`.

### Handle a rejected message

When Slack doesn't confirm a message, `send` throws an ``IncomingWebhookError`` with the HTTP status and the error text from Slack:

```swift
do {
    try await webhook.send(text: "Deploy finished")
} catch let error as IncomingWebhookError {
    // For example, 404 and "no_team" when the webhook URL is wrong.
    print(error.statusCode, error.message)
}
```

When the request itself fails, `send` throws the transport's error. Keep that error out of CI logs, because it can contain the webhook URL, which is a secret. For example, printing a connection error from `URLSessionTransport` shows the URL. Print its `localizedDescription` instead.

The client does not retry. When Slack rate limits the webhook, ``IncomingWebhookError/retryAfter`` tells how long to wait.

### Use URLSession

To build without SwiftNIO, pass the transport from [swift-openapi-urlsession](https://github.com/apple/swift-openapi-urlsession) instead:

```swift
import OpenAPIURLSession

let webhook = IncomingWebhookClient(url: webhookURL, transport: URLSessionTransport())
```

### What a webhook can't do

A message always goes to the channel chosen when the app was installed, with the name and icon from the app's configuration. A webhook doesn't return the timestamp of the message, and can't update or delete it. To choose the channel, or to update or delete a message later, post with `chat.postMessage` in `SlackClient`.

Webhook triggers of Workflow Builder take a different payload, which this client doesn't send.

## Topics

### Sending messages

- ``IncomingWebhookClient``
- ``IncomingWebhookError``
