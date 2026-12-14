# Live Slack delivery tests

Use two dedicated apps in a sandbox workspace, one per transport. Give each
bot `chat:write` and `groups:history`, subscribe to the `message.groups` bot
event, install or reinstall after changing scopes, and invite both bots to
an otherwise empty private channel. Use the channel ID for `SLACK_E2E_CHANNEL`.
Keep credentials in a secret store. Run one test at a time and stop any other
Socket Mode consumer for the test app.

## Pre-release check

Configure both apps as described below and export these variables from
your secret manager or a trusted shell file outside the checkout.

| Variable | Value |
| --- | --- |
| `SLACK_E2E_CHANNEL` | Private channel ID shared by both apps |
| `SLACK_E2E_SOCKET_BOT_TOKEN` | Socket Mode bot token |
| `SLACK_E2E_APP_TOKEN` | Socket Mode app-level token with `connections:write` |
| `SLACK_E2E_HTTP_BOT_TOKEN` | HTTP bot token |
| `SLACK_E2E_SIGNING_SECRET` | HTTP app signing secret |

With the tunnel running and the callback configured, run this from the
repository root before publishing.

```sh
make test-e2e-release
```

This checks for all five variables, then runs Socket Mode and HTTP in
sequence, stopping on failure. It creates no tags or releases. The
`SlackAppE2ETests` target ignores ordinary Slack credentials. Leave
`SLACK_E2E_MODE` unset outside individual test commands. The default
`swift test` build excludes the live tests.

## WebSocket

Enable Socket Mode. Export the two Socket Mode variables above. Run `make test-e2e SLACK_E2E_MODE=hello`
to check bot authentication and receipt of a decoded Slack hello without
posting. Even this check opens a real connection that can receive events.
Run `make test-e2e SLACK_E2E_MODE=socket` to exercise event delivery.

## Signed HTTP

Leave Socket Mode disabled. Export both HTTP variables above. Start a tunnel to the dedicated loopback listener
with `ngrok http 127.0.0.1:18080 --inspect=false`. Keep it running through
verification and delivery.

Choose one way to configure the callback.

- **App settings**. Run `make test-e2e SLACK_E2E_MODE=verify`. Once Hummingbird starts, enter
  `https://<tunnel-host>/slack/events` as the Events API request URL in
  Slack's app settings. The test waits for a signed challenge and a nonempty
  response. Confirm Slack marks the URL verified and save the settings.
- **App manifest**. Export the dedicated HTTP app's manifest, preserve its
  other settings and apply the following settings with `apps.manifest.update`.
  Substitute the current tunnel host at runtime. Keep the rendered manifest
  and app credentials outside the checkout. A manifest update can succeed
  without sending a URL verification challenge, so skip `verify` on this path.

```yaml
settings:
  socket_mode_enabled: false
  event_subscriptions:
    request_url: https://<tunnel-host>/slack/events
    bot_events:
      - message.groups
```

Run `make test-e2e SLACK_E2E_MODE=http` to test actual delivery. Remove the temporary
callback or delete the test app before stopping the tunnel. Reconfigure the
callback if the URL changes.

## What a pass means

Every mode calls Slack's `auth.test`. The two delivery modes post one UUID
marker using the receiving bot's `chat.postMessage`. The Swift router must
receive a message with the matching channel, text and Slack timestamp.
The test calls `chat.delete` after delivery or cancellation of the event
wait. Inspect the test channel for leftovers if interrupted. The 45-second
deadline starts after compilation. A timeout can indicate a missing event
subscription, a competing connection, or an unreachable callback URL.

A delivery pass checks the handler, including HTTP signature verification
in HTTP mode. It does not establish whether Slack received the acknowledgement
or retried. Keep these tests out of untrusted pull request jobs.
