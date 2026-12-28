# Codex Agent for Slack

A Slack [agent](https://docs.slack.dev/ai/agents) built with swift-slack. It answers direct messages, mentions, and messages in Slack Code channels with [Codex](https://github.com/openai/codex), through [swift-codex](https://github.com/ainame/swift-codex), and streams each reply as Codex works.

In DMs and other channels, each thread is one conversation. Reply in the thread to continue it: in DMs and in channel threads the agent has joined, replies need no mention. In a Slack Code channel, the whole channel is one conversation: every message in it, top-level or in a thread, continues it.

It follows the agent response loop from [Developing an agent](https://docs.slack.dev/ai/developing-agents):

- **Suggested prompts**: when someone opens the Messages tab (`app_home_opened` with `tab: "messages"`), it sets prompts with `assistant.threads.setSuggestedPrompts`.
- **Threads**: replies in a channel thread the agent has answered in reach it through `message.channels` and `message.groups`. Replies that mention it are left to `app_mention`. After a restart, `conversations.replies` shows whether the bot has posted in the thread. When the agent joins a thread it has not seen, such as on a mention partway through a discussion or after a restart, the prompt starts with the thread so far.
- **Code channels**: a channel whose `conversations.info` reports `properties.record_channel.record_type` as `agent_channel` is a Slack Code channel. Every person's message there is a turn, without a mention, from anyone `ALLOWED_USER_IDS` allows. A top-level message gets a top-level reply, and a thread reply gets a reply in its thread, but both belong to the channel's one session. Channels created by the app or already handled as Code channels keep that identity even if a later lookup fails. The lookup is cached: for good for a code channel, for 10 minutes for another channel, and not at all when it fails, so the next message tries again. The first prompt in a code channel starts with the channel's recent messages, oldest first, and the message the channel was started from when Slack reports one.
- **Sessions**: each DM or channel thread is an agent session, and so is each code channel. It calls `agents.sessions.setStatus` with `processing` and a title taken from the first message, without `thread_ts` for a code channel, and `chat.stopStream` returns the session to `active`. A session answers one message at a time; a message that arrives meanwhile gets an ephemeral busy notice, which in a code channel can come from someone else's turn.
- **One turn per message**: a message that mentions the bot arrives both as `message` and as `app_mention`, and Slack retries events it thinks were lost. The app remembers recent event IDs and message timestamps, so each message starts at most one turn, and it ignores its own and other bots' messages. Event handlers return at once and route the message in a task, because a turn can take minutes and Socket Mode runs at most 64 handlers at once by default.
- **Streaming**: commands, web searches, file edits, and tool calls appear as task cards (`task_update` chunks in `timeline` mode). The answer streams as `markdown_text` chunks through `chat.startStream`, `chat.appendStream`, and `chat.stopStream`.
- **Stop button**: subscribing to `agent_session_stopped` makes Slack show a stop button while the session is processing. Slack ends the session and its streaming message itself, so the agent marks the reply's `StreamingMessage.Delivery`, which it registered with the turn before its first await: the delivery drops what it has not sent and stops subsequent calls once it observes the signal, even when Codex has already finished and only the closing call or its retry remains. The agent then interrupts the Codex turn and ends a question waiting for a click, and sends no stopped notice, question update, or rename. After producer cleanup, the app resets the session to `active`; archiving skips that reset so the channel stays closed. An event without `thread_ts` stops every turn in its channel, including thread sessions; one with `thread_ts` stops that thread's ordinary session. A known Code channel always stops its shared session, regardless of the supplied thread timestamp. Messages and card questions still being routed there, such as one waiting for its channel lookup, are discarded too; messages sent after the stop start turns as usual.
- **Renaming**: after `agent_session_title_changed`, it stops proposing titles for that session, which is the code channel's when the event has no `thread_ts`.
- **Tools**: Codex can rename the session, read the conversation, and ask the person to choose, through tools that act in Slack. See below.
- **Cards**: Codex can call a `show_cards` tool, and the answer ends with cards or a carousel with Open and "Ask about this" buttons. See below.
- **Feedback**: every reply ends with `feedback_buttons` in a `context_actions` block, and a click gets an ephemeral reply.

## Cards from the agent's answer

The agent never writes Block Kit. The Codex runtime registers a `show_cards` tool with Codex, using swift-codex's experimental client-defined tools (`ThreadOptions.dynamicTools`). Each card has an optional title, subtitle, body, `https` link, and follow-up question, and Codex calls the tool when a few items deserve to stand out:

```json
{"cards": [{"title": "Agent sessions", "body": "How Slack shows the stop button.", "url": "https://docs.slack.dev/ai/agent-sessions", "ask": "How does the stop button work?"}]}
```

- `AgentToolset.handle` only checks the arguments of `show_cards`. Invalid ones get `success: false` with a message, so Codex can retry. The handler must not wait on another request to the same app server.
- The cards are read from the completed `dynamicToolCall` item and stream nothing. When the answer is done, `SlackUI` turns them into a `card`, or a `carousel` for two to ten cards, within the card block's limits (150 characters for titles and subtitles, 200 for bodies).
- The app decides the buttons: Open for an `https` link, and "Ask about this", which posts the question in the thread and answers it. The model cannot add other actions or links.
- When the answer finishes, the producer yields the cards as a `StreamingMessage.Part.blocks` chunk. Feedback buttons are passed separately to `streamMessage` as the closing message's `blocks`.
- Tools are registered when a Codex thread starts. A thread resumed after an idle close keeps them.

## Tools that act in Slack

Besides `show_cards`, the Codex runtime registers conversation and Code channel tools. Each turn gets a `SlackAgentTools` scoped to its session, the thread its reply goes into, and the person it answers.

| Tool | What it does |
| --- | --- |
| `set_title` | Renames the session with `agents.sessions.rename`. It refuses once the person has renamed the session (`agent_session_title_changed`). |
| `read_slack` | Returns up to 50 recent messages from the thread the reply goes into or from its channel, with `conversations.replies` or `conversations.history`. A top-level reply in a code channel has no thread, so it reads the channel. It cannot read other conversations. |
| `start_code_channel` | Offered in ordinary conversations to create or reuse a Code channel for editing, implementation, tests or substantial coding work, preserves the origin link, registers `/review` and `/run`, and starts the original task there once. The agent decides when to call it; there is no keyword heuristic. Inside a Code channel it works on the task directly, without this tool. Rename and channel-decoration failures do not trigger another handoff. |
| `publish_code_view` | Publishes HTML, unified diff, Block Kit, an existing Canvas or a PR URL in the current Code channel. Stable keys update the same artifact. Codex diff notifications also update the channel's diff view automatically. |
| `archive_code_channel` | Posts and attaches a summary, shares it back to the origin thread when linked, then archives the channel and stops the turn. The tool is reserved for a person's request to end the task. |
| `ask_user` | Posts the question where the reply goes, with a button per option, sets the session to `suspended`, and returns the option the person picks. Only that person can answer; the question expires after 10 minutes. |

Tool calls appear as task cards, and failures go back to Codex as messages it can act on. swift-codex runs a tool handler while it reads the app-server's messages, so a waiting `ask_user` holds every other message, including the reply to an interrupt. The stop button therefore ends the question before it interrupts the turn.

## Streaming with AsyncSequence

The library streams any `AsyncSequence` of `StreamingMessage.Part`. The demo creates each reply with `client.makeStreamingMessage`, which makes no request and returns a `StreamingMessage.Delivery`, and sends an `AsyncThrowingStream` with it. A demo-local `TurnProducer` stop control runs production in a structured child scope, so a stop can cancel it independently of Slack delivery:

```swift
let (parts, continuation) = AsyncThrowingStream.makeStream(of: StreamingMessage.Part.self)
let producer = TurnProducer()
let delivery = client.makeStreamingMessage(
    channel: channel,
    threadTs: replyThreadTs, // nil for a top-level reply in a code channel
    recipient: .init(userId: userId, teamId: teamId),
    blocks: feedbackBlocks,
)
// Register both before awaiting. When Slack stops the session, the stop handler calls
// producer.stopSession() and then `await delivery.notifySessionStopped()`.
await withTaskGroup(of: Void.self) { group in
    group.addTask {
        await producer.run {
            defer {
                // A stream ending after a session stop must not look finished.
                if producer.isSessionStopped {
                    continuation.finish(throwing: StreamingMessage.SessionStopped())
                } else {
                    continuation.finish()
                }
            }
            for await text in agent.tokens(for: prompt) {
                continuation.yield(.markdown(text))
            }
        }
    }
    defer { group.cancelAll() }

    do {
        try await delivery.send(parts)
    } catch is StreamingMessage.SessionStopped {
        // Slack ended the stream: send no more content or tool updates.
    } catch {
        producer.cancel()
        // Then set the session back to `active`, which a failed delivery leaves `processing`.
    }
}
```

- `TurnProducer.run` races production against a stop signal and cancels the remaining child. The enclosing group waits for producer cleanup before the demo clears the busy session, including when delivery fails or Slack stops the session.
- `TurnProducer` records why production stopped. `cancel()` is the app's own graceful stop: the message is still streaming, so the producer can yield a stopped notice and the delivery finishes the message. `stopSession()` records that Slack ended the session, which the tools check before every Slack call.
- Parts include `.markdown`, `.task`, `.plan(title:)`, and `.blocks`. Blocks are streamed in order with other parts; the `blocks:` argument adds blocks at the bottom of the finished message.
- The delivery collects parts while requests are in flight, merges adjacent markdown up to 12,000 characters and blocks up to 50, and spaces calls by `minimumInterval` (1 second by default).
- Finishing the input sends remaining parts and closing blocks with `chat.stopStream`. Notifying the reply's delivery with `notifySessionStopped()`, or ending the input with `StreamingMessage.SessionStopped`, discards them and stops subsequent calls once delivery observes the signal. A request that already passed its stop check may still begin. Only the delivery also works once the input has finished, while the closing calls or their `Retry-After` waits remain; it also ends delivery while Codex is idle. Neither makes a cleanup stop. Cancelling the task calling `send` discards unsent content and makes one best-effort empty stop if the timestamp is known.
- If the input throws, buffered parts and closing blocks are sent before the error is rethrown. If a Slack call fails, the message is stopped without additional chunks or blocks before rethrowing. HTTP 429 responses are retried after `Retry-After`, up to three attempts.
- The library's streaming tests use fake transports and HTTP responses. The API requires the `WebAPI_Chat` trait, enabled by this demo.

## Setup

### 1. Create the Slack app

Agent features require a paid plan or a [Developer Program](https://api.slack.com/developer-program) sandbox. Create an app [from this manifest](https://api.slack.com/apps):

```yaml
display_information:
  name: Codex Agent
features:
  code_channels:
    enabled: true
  agent_view:
    agent_description: Ask Codex about the code in its workspace.
  app_home:
    home_tab_enabled: false
    messages_tab_enabled: true
    messages_tab_read_only_enabled: false
  bot_user:
    display_name: Codex Agent
    always_online: true
oauth_config:
  scopes:
    bot:
      - app_mentions:read
      - assistant:write
      - channels:history
      - channels:read
      - chat:write
      - code_channels:manage
      - files:write
      - groups:history
      - groups:read
      - im:history
      - im:read
      - im:write
settings:
  event_subscriptions:
    bot_events:
      - agent_session_stopped
      - agent_session_title_changed
      - app_home_opened
      - app_mention
      - message.channels
      - message.groups
      - message.im
  interactivity:
    is_enabled: true
  org_deploy_enabled: false
  socket_mode_enabled: true
```

Install the app, create an app-level token with the `connections:write` scope, and copy the bot token (`xoxb-...`) and the app-level token (`xapp-...`).

### 2. Install Codex

```bash
brew install --cask codex
codex login
```

The agent runs Codex with a read-only sandbox by default. Set `CODEX_WORKSPACE` to a repository to ask about it; otherwise Codex works in an empty temporary directory and answers general questions. Each Slack session, a thread or a code channel, runs its own Codex thread in its own `codex app-server` process, because swift-codex allows one active turn per process. A session idle for 10 minutes closes its process, and its next message resumes the Codex thread in a new one. A stopped turn is interrupted and read to its end before the session's next turn starts. Stop events in a Code channel stop its shared turn even if the event includes a thread timestamp. The app signals Codex directly, cancels pending questions/uploads, discards further stream output, and resets the session to `active` after cleanup; Slack does not clear `processing` automatically. Archiving keeps the session closed instead. Logs show `Received agent stop event`, `Stopping turn`, and the Codex interruption acknowledgement or failure.

To enable coding, set both `CODEX_WORKSPACE` (a local Git checkout) and `CODEX_SESSION_WORKSPACES` (a private directory outside that repository). Only Code channels become writable; ordinary Slack threads retain their read-only sandbox.

Each channel gets a Git worktree registered with `CODEX_WORKSPACE`, for example `$CODEX_SESSION_WORKSPACES/code-C012ABC`, on the unique topic branch `slack-code/C012ABC/work`. Allocation starts from the source checkout's committed `HEAD`, preserving its working files and uncommitted changes. Worktrees share the repository's objects, refs, configuration and remotes; unlike the previous independent clones, `origin` is retained. Keep commits on the session topic branch and use a PR to integrate them. The context bar shows the repository name, topic branch and local checkout path.

The private `$CODEX_SESSION_WORKSPACES/.sessions/C012ABC.json` record stores the canonical source, worktree path, branch, Git metadata and Codex conversation ID. Keep this directory backed up alongside the repository and the agent's original `CODEX_HOME`. The record is written atomically, under an allocation lock, and the conversation is saved before its first turn. An app restart or idle-process restart reuses the same worktree and conversation after validating the record and Git registration. Changing the source repository or session root is not an automatic migration. Use separate session roots for different repositories; run one agent instance per session root (the allocation lock does not serialize Codex turns across multiple app processes).

Use a Codex CLI that supports named permission profiles (`--permission-profile` in `codex sandbox --help`). Writable sessions use a process-local profile extending `:workspace`, with `on-request` approvals, equivalent to Auto within the granted paths. Legacy `sandbox_mode` is set to read-only as a fallback; an older CLI cannot use the worktree's Git grants until upgraded. Ordinary commands and edits run automatically; requests for additional permissions appear as Slack approval buttons. The writable session profile grants only the checkout, its own Git administrative directory, the shared object store, and the session branch's refs/reflogs namespace. The main checkout, its index, shared Git config/hooks, other worktree indexes and unrelated refs are not additional writable roots. Git `add` and `commit` can update the topic branch; global operations such as garbage collection, shared config changes or updating other branches may require approval and should be managed outside the agent. Network access remains disabled in the session sandbox; automatic Git maintenance is disabled so a commit does not rewrite shared packed refs or prune other sessions. Outside-checkout working directories and grant roots are refused; absent handlers, timeout, cancellation and session stop deny requests. The source repository should contain only material the agent is allowed to read: `.env` files and escaping symlinks cause allocation/reuse to fail.

#### Uploading images and other files

The agent's `upload_file(path, title)` tool uploads a regular file from the current writable Code channel worktree and shares it in that channel. Paths may be relative to the worktree or absolute within it. The demo limits uploads to non-empty files up to 20 MiB, refuses symlinks, outside paths, Git metadata and `.env` files, and stops unfinished uploads when the session is stopped. Ordinary Slack threads cannot use this tool.

Add the `files:write` bot scope shown in the manifest and reinstall the Slack app before using uploads. The host app requests a signed upload URL, sends the bytes, then calls `files.completeUploadExternal` with the current channel. Slack tokens stay in the app process; the Codex process does not need Slack CLI credentials or extra network access. A failure is returned to the agent as a tool error. A stop cancels byte transfer and prevents subsequent steps; a finalization request already sent may still complete, and existing files are not deleted.

The result includes `file_id`, an optional `permalink`, and `slack_file: {"id":"F..."}`. To show an uploaded image as an artifact, the agent can pass an image block to `publish_code_view` with `type: "block_kit"`, a stable key, and content such as `[{"type":"image","alt_text":"Screenshot","slack_file":{"id":"F..."}}]`. The upload shares a file in the channel; publishing the view is a separate tool call. This does not add image download/vision input handling for files posted by users.

Codex persists tool definitions with its conversation. A conversation created before `upload_file` existed will keep its previous tools after restart. Create a new Code channel to get the new tool, or deliberately reset only the existing channel's Codex conversation: stop the app, back up its `.sessions/<channel>.json` and retain the old `conversation_id`, remove that field and set `conversation_ready` to `false`, then restart. This keeps the worktree and branch but starts a fresh Codex conversation; the previous conversation remains in Codex history.

#### Workspace recovery and cleanup

Sessions ending or being archived never delete their worktrees, branches, or records. Inspect them with:

```bash
git -C "$CODEX_WORKSPACE" worktree list --porcelain
git -C "$CODEX_SESSION_WORKSPACES/code-C012ABC" status
git -C "$CODEX_SESSION_WORKSPACES/code-C012ABC" log --oneline --decorate
```

A missing/invalid worktree, changed branch, corrupt record, mismatched repository or failed conversation resume stops the turn with recovery instructions; the app does not silently allocate a replacement. Stop the app, back up the record and all work first, and restore the recorded path/branch. If the checkout or repository was moved, restore its recorded location and run `git -C "$CODEX_WORKSPACE" worktree repair "$CODEX_SESSION_WORKSPACES/code-C012ABC"`. Restore missing checkout files from backup; `repair` fixes metadata, not lost files. An interrupted allocation may have left a record with `git_directory: null`: inspect the registered worktree and branch, then fill in its canonical `git rev-parse --absolute-git-dir` only after verifying the source/common directory and channel. Do not discard a record to work around corruption. For conversation errors, restore the original Codex login, `CODEX_HOME`, and conversation history; the JSON ID does not itself contain the conversation.

After the channel is permanently retired, stop the app and publish or otherwise preserve all commits and uncommitted/untracked files. Then remove the clean worktree without forcing deletion:

```bash
git -C "$CODEX_WORKSPACE" worktree remove "$CODEX_SESSION_WORKSPACES/code-C012ABC"
# Keep its branch and session record as recovery/audit data.
# Delete the branch only after confirming all commits are preserved, using git branch -d.
```

A later request in that channel reports the missing worktree; it will not start fresh. Do not run `git worktree prune` before recovering a missing checkout. These operations follow [Git's worktree management](https://git-scm.com/docs/git-worktree).

#### Migrating old independent clones

Old UUID/hex-named clones may contain unpublished commits and files. The app never deletes, overwrites, adopts, or prunes them. The new stable `code-C012ABC` worktree starts from the source's `HEAD` and does not automatically recover an old clone or its Codex conversation. Before migrating, stop the app, inspect each old clone with `git status` and `git log --all --oneline`, copy uncommitted/untracked files to a backup, and preserve commits with `git bundle create /safe/backup.bundle --all` (bundles do not include uncommitted files). Fetch the bundle into the source repository under a recovery branch, then cherry-pick the desired commits onto the new session topic branch. Keep the old clone and bundle until the migrated work is verified. If the previous conversation ID is known and still available in the same `CODEX_HOME`, an operator may back up and edit the new session record's `conversation_id` before restarting; otherwise the new worktree starts a new conversation. Do not set that field to an unrelated conversation.

The generated manifest model does not represent `features.code_channels`, so configure this YAML directly and reinstall the app for its new scope. In HTTP mode add `features.code_channels.slash_command_url` alongside the request URLs. Code channel `info` context items are used; `code_channel_action` has no upstream java-slack-sdk model and is not handled. Generated readback also omits views, summary messages and item types. Canvas publication uses an existing canvas ID.

### 3. Decide who can use it

> [!WARNING]
> The read-only sandbox stops Codex from writing files, not from reading them. Codex can read anything your user account can, such as `~/.ssh` or another project's `.env`, and whatever it reads can end up in a Slack reply. Run the agent only for people you trust with that access.

The demo limits that exposure:

- `ALLOWED_USER_IDS` optionally lists the Slack user IDs the agent answers, comma-separated, and other people get an ephemeral notice. Without it the agent answers everyone and logs a warning at startup; set it when other people share the workspace.
- The app refuses a `CODEX_WORKSPACE` that contains the app's `.env` file or has a `.env` file of its own, and uses an empty directory when it is not set. If you supply tokens through environment variables and no `.env` file exists, the workspace can contain the app's directory.
- Codex starts with only the variables it needs (`PATH`, `HOME`, locale, and `CODEX_HOME`), so exported Slack tokens do not reach it.

Messages from anyone in a thread the agent joins, or in a code channel, can still go into its prompt as context, so treat what they write as untrusted input.

### 4. Configure and run

```bash
cd DemoApps/codex-agent
cp .env.example .env   # then fill in the tokens
swift run codex-agent
```

The app requires the Codex CLI. Its tests use scripted Codex output and a fake Slack transport, so they run without Codex credentials or a live Slack workspace.

To use the Hummingbird HTTP adapter instead of Socket Mode, set `SLACK_SIGNING_SECRET`, point the manifest's request URLs at the server, and run `swift run --traits HummingbirdHTTPAdapter codex-agent`.

## Layout

- `Sources/CodexAgent/SlackResponse.swift`: the demo's `checked(_:)` helper for non-streaming Web API responses with `"ok": false`; streaming uses the library's `StreamingMessage.Error`
- `Sources/CodexAgent/App.swift`: the entry point and Slack event, action and command handlers
- `Sources/CodexAgent/AgentConfiguration.swift`: environment loading, transport settings and workspace validation
- `Sources/CodexAgent/TurnRouter.swift`: which messages become turns, in which session, and where the reply goes; duplicate filtering
- `Sources/CodexAgent/ChannelRegistry.swift`: actor-isolated channel identity, origin links, lookup caching and stop scopes
- `Sources/CodexAgent/AgentResponder.swift`: the response loop for one message, busy sessions, and the stop button
- `Sources/CodexAgent/TurnProducer.swift`: the stop control for a turn's producer, telling a local cancellation from a session Slack stopped
- `Sources/CodexAgent/PromptBuilder.swift`: first-turn Slack history and origin context for Codex
- `Sources/CodexAgent/ConversationHistory.swift`: reading a thread or a code channel for the prompt and the tools
- `Sources/CodexAgent/CodeChannelLifecycle.swift`: channel creation and setup in the caller task, idempotency and initial properties/commands
- `Sources/CodexAgent/SessionWorkspaces.swift`: persistent writable worktrees and conversation records on a dedicated serial executor; a file lock coordinates separate app processes
- `Sources/CodexAgent/WorktreeGitRoots.swift` and `WorkspaceSandbox.swift`: named Git metadata grants and the process-local permission profile
- `Sources/CodexAgent/CodeTools.swift`: Code channel tool schemas and typed view arguments
- `Sources/CodexAgent/CodexRuntime.swift` and `CodexSession.swift`: actor-owned turn controls, per-session Codex processes, conversation resume and coordinated idle shutdown after all queued and draining runs finish
- `Sources/CodexAgent/TurnControl.swift`: interrupting Codex even when Slack delivery is blocked
- `Sources/CodexAgent/NotificationTranslator.swift`: Codex notifications mapped to tasks, text, cards and diffs
- `Sources/CodexAgent/ToolRouter.swift`, `AgentToolset.swift` and `CodeTools.swift`: Codex tool registration, actor-isolated dispatch and approval handlers
- `Sources/CodexAgent/Feedback.swift`: the feedback buttons and their action handler
- `Sources/CodexAgent/SlackUI.swift`: the card vocabulary and Block Kit construction for cards and questions
- `Sources/CodexAgent/SlackAgentTools.swift`: the tools' Slack side
- `Sources/CodexAgent/PendingQuestions.swift`: question ownership, timeout and cancellation while waiting for a click

Run the tests with `swift test`. Lifecycle tests also require `python3` on `PATH`: they launch a local fake app-server through the real Codex session and stdio transport, without a Codex login or network access.
