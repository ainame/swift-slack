# ``SlackClient``

Call the Slack Web API with typed requests and responses.

## Overview

`SlackClient` is the Web API layer of the `swift-slack` package. Use it on its own for scripts, CLIs, and CI jobs, or through `SlackKit` inside an app. It provides:

- ``Slack``, which configures authentication and middleware for a transport you choose
- generated Web API operations on ``Slack/client``, such as `chatPostMessage` and `viewsOpen`
- request and response models in `Components.Schemas`, with top-level aliases such as `User` and `Message` for the shared models

For Socket Mode, signed HTTP requests, routing, acknowledgements, and Events API payload types, use `SlackKit`, which adds the `SlackApp` runtime on top of this module.

### Choose a transport

`SlackClient` is generated with [swift-openapi-generator](https://github.com/apple/swift-openapi-generator), so it works with any `ClientTransport` from that ecosystem, such as [AsyncHTTPClient](https://github.com/swift-server/swift-openapi-async-http-client) on servers or [URLSession](https://github.com/apple/swift-openapi-urlsession) in Apple-platform apps.

### Where the API comes from

Web API methods and request parameters come from the community-maintained [slack-api-ref](https://github.com/slack-ruby/slack-api-ref). Response and event models follow the model classes of Slack's official [java-slack-sdk](https://github.com/slackapi/java-slack-sdk), and a method is available only when that SDK has a recorded response for it. Almost every model property is optional, because Slack omits fields depending on the method, the object and the workspace. To upgrade from the models of earlier releases, see [Migrating to 2027.1.0](https://ainame.github.io/swift-slack/documentation/slackkit/migratingto2027) in the SlackKit documentation.

## Topics

### Essentials

- <doc:GettingStarted>
- <doc:Traits>
- ``Slack``

### Streaming messages

- <doc:StreamingMessages>
- ``StreamingMessage``

### Organization APIs

- <doc:OrganizationAPIs>
- ``SCIMClient``
- ``AuditLogsClient``

### Code channels

- <doc:CodeChannels>
- ``CodeChannel``
