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

This checks for all five variables, then runs the `socket`, `http` and
`http-retry` modes in sequence, stopping on failure. It creates no tags or releases. The
`SlackAppE2ETests` target ignores ordinary Slack credentials. Leave
`SLACK_E2E_MODE` unset outside individual test commands. The default
`swift test` build excludes the live tests.

## WebSocket

Enable Socket Mode. Export the two Socket Mode variables above. Run `make test-e2e SLACK_E2E_MODE=hello`
to check bot authentication and receipt of a decoded Slack hello without
posting. Even this check opens a real connection that can receive events.
Run `make test-e2e SLACK_E2E_MODE=socket` to exercise event delivery.

## Custom step

Run `make test-e2e SLACK_E2E_MODE=step` to run a custom step in a real workflow over Socket Mode.
Besides the two Socket Mode variables, it needs `SLACK_E2E_STEP_WEBHOOK_URL`, the URL of a webhook
trigger. Anyone with that URL can start the workflow, so store it like a credential. The channel
variable is not used, and `make test-e2e-release` does not run this mode.

Set up the Socket Mode app once in a sandbox that supports workflows:

1. Merge the following into the app's manifest, preserving its other settings. Bot events are a
   list, so add `function_executed` to the events that are already there.

   ```json
   {
     "settings": {
       "org_deploy_enabled": true,
       "function_runtime": "remote",
       "event_subscriptions": { "bot_events": ["function_executed"] }
     },
     "functions": {
       "swift_slack_e2e": {
         "title": "swift-slack live test",
         "description": "Returns its inputs with run and score increased",
         "input_parameters": {
           "marker": { "type": "string", "title": "Marker", "description": "Identifies the test run", "is_required": true, "name": "marker" },
           "run": { "type": "integer", "title": "Run", "description": "Counts the runs of the step", "is_required": true, "name": "run" },
           "score": { "type": "number", "title": "Score", "description": "Number with decimal limits", "minimum": 0.5, "maximum": 26.2, "is_required": true, "name": "score" }
         },
         "output_parameters": {
           "marker": { "type": "string", "title": "Marker", "description": "Identifies the test run", "is_required": true, "name": "marker" },
           "run": { "type": "integer", "title": "Run", "description": "Counts the runs of the step", "is_required": true, "name": "run" },
           "score": { "type": "number", "title": "Score", "description": "Number with decimal limits", "is_required": true, "name": "score" }
         }
       }
     },
     "workflows": {
       "swift_slack_e2e_workflow": {
         "title": "swift-slack live test",
         "description": "Runs the live test step twice",
         "input_parameters": {
           "marker": { "type": "string", "title": "Marker", "description": "", "is_required": true, "name": "marker" }
         },
         "steps": [
           {
             "id": "0",
             "function_id": "#/functions/swift_slack_e2e",
             "inputs": { "marker": "{{inputs.marker}}", "run": 1, "score": 13.1 }
           },
           {
             "id": "1",
             "function_id": "#/functions/swift_slack_e2e",
             "inputs": { "marker": "{{steps.0.marker}}", "run": "{{steps.0.run}}", "score": "{{steps.0.score}}" }
           }
         ]
       }
     }
   }
   ```

2. Save this as `webhook.json` outside the checkout, and create the trigger from a Slack CLI project
   linked to the app with `slack trigger create --trigger-def webhook.json`. The command prints the URL.

   ```json
   {
     "type": "webhook",
     "name": "swift-slack live test",
     "workflow": "#/workflows/swift_slack_e2e_workflow",
     "inputs": { "marker": { "value": "{{data.marker}}" } }
   }
   ```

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

Run `make test-e2e SLACK_E2E_MODE=http` to test actual delivery.

Run `make test-e2e SLACK_E2E_MODE=http-retry` to test when HTTP mode responds.
It runs an app twice, with `processBeforeResponse` off and on. Each run posts
two messages. The first delivery of one takes the handler six seconds, longer
than the three seconds Slack waits, and the handler throws on the first
delivery of the other. This takes about half a minute.

Remove the temporary
callback or delete the test app before stopping the tunnel. Reconfigure the
callback if the URL changes.

## What a pass means

Every mode calls Slack's `auth.test`. The `socket` and `http` modes post one UUID
marker using the receiving bot's `chat.postMessage`. The Swift router must
receive a message with the matching channel, text and Slack timestamp.
The test calls `chat.delete` after delivery or cancellation of the event
wait. Inspect the test channel for leftovers if interrupted. The 45-second
deadline starts after compilation. A timeout can indicate a missing event
subscription, a competing connection, or an unreachable callback URL.

The `step` mode posts no message. The workflow runs the step twice and passes the outputs of the
first run to the second, so a pass means that Slack delivered `function_executed`, accepted the
completion and passed the outputs on. It does not cover buttons, modals or `fail(error:)`.
`slack platform activity` shows how Slack recorded the run.

The `http-retry` mode posts two messages in each run and deletes them. With
`processBeforeResponse` off, a pass means that Slack delivered each message
once, so it accepted the response before the slow handler finished and didn't
see the error. With it on, a pass means that Slack delivered both again, with
the reasons `http_timeout` and `http_error`. It watches for five seconds after
the slow handler finishes, so it covers Slack's first retry but not the later
ones, which come after one and five minutes. It does not cover slash commands
or interactions.

A `socket` or `http` pass checks the handler, including HTTP signature verification
in HTTP mode. It does not establish whether Slack received the acknowledgement
or retried. Keep these tests out of untrusted pull request jobs.
