# Live Slack delivery tests

Use two dedicated apps in a sandbox workspace, one per transport. Give each
bot `chat:write` and `groups:history`, subscribe to the `message.groups` bot
event, install or reinstall after changing scopes, and invite both bots to
an otherwise empty private channel. Use the channel ID for `SLACK_E2E_CHANNEL`.
Keep credentials in a secret store. Run one test at a time and stop any other
Socket Mode consumer for the test app.

The tests are opt-in. From the repository root, define this shell function
with the HTTP adapter enabled for all modes.

```sh
run_live_slack_test() {
  SLACK_E2E_MODE="$1" swift test --traits default,HummingbirdHTTPAdapter --filter LiveSlackTests
}
```

## WebSocket

Enable Socket Mode. Export the app's `SLACK_BOT_TOKEN` and `SLACK_APP_TOKEN`
(app-level token with `connections:write`). Run `run_live_slack_test hello`
to check bot authentication and receipt of a decoded Slack hello without
posting. Even this check opens a real connection that can receive events.
Run `run_live_slack_test socket` to exercise event delivery.

## Signed HTTP

Leave Socket Mode disabled. Export the HTTP app's `SLACK_BOT_TOKEN` and
`SLACK_SIGNING_SECRET`. Start a tunnel to the dedicated loopback listener
with `ngrok http 127.0.0.1:18080 --inspect=false`. Keep it running through
verification and delivery.

Choose one way to configure the callback.

- **App settings**. Run `run_live_slack_test verify`. Once Hummingbird starts, enter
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

Run `run_live_slack_test http` to test actual delivery. Remove the temporary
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
