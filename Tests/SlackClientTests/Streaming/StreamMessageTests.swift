import Foundation
import HTTPTypes
import Logging
import OpenAPIRuntime
import SlackBlockKit
@testable import SlackClient
import Testing

/// Streams through the generated client against a fake HTTP transport.
struct StreamMessageTests {
    typealias Part = StreamingMessage.Part

    @Test(.timeLimit(.minutes(1)), arguments: ["chatStartStream", "chatAppendStream"])
    func `fails and cancels a paused input without another part`(method: String) async {
        let http = SlackHTTP(failing: method, code: "not_in_channel")
        let client = await Slack(transport: http, configuration: .init(token: "xoxb-test")).client
        let (parts, continuation) = AsyncThrowingStream.makeStream(of: Part.self)
        defer { continuation.finish() }
        let sending = Task { try await client.streamMessage(parts, channel: "C1", minimumInterval: .zero) }
        continuation.yield(.markdown("first"))
        if method == "chatAppendStream" {
            await http.waitForRequests(1)
            continuation.yield(.markdown("second"))
        }
        await #expect(throws: StreamingMessage.Error.self) { try await sending.value }
        if case .terminated = continuation.yield(.markdown("never sent")) {} else {
            Issue.record("Input iteration was not cancelled")
        }
        let requests = await http.requests
        #expect(requests.map(\.operationID) == (method == "chatStartStream"
                ? ["chatStartStream"] : ["chatStartStream", "chatAppendStream", "chatStopStream"]))
    }

    @Test
    func `sends the start, append, and stop requests Slack expects`() async throws {
        let http = SlackHTTP()
        let client = await Slack(transport: http, configuration: .init(token: "xoxb-test")).client
        let (parts, continuation) = AsyncStream.makeStream(of: Part.self)
        let task = StreamingMessage.TaskUpdate(
            id: "t1",
            title: "Search",
            status: .complete,
            sources: [.init(text: "Docs", url: "https://docs.slack.dev")],
        )
        let sending = Task {
            try await client.streamMessage(
                parts,
                channel: "C1",
                threadTs: "1.0",
                recipient: .init(userId: "U1", teamId: "T1"),
                taskDisplay: .plan,
                blocks: [.divider(DividerBlock())],
                sessionStatus: "suspended",
                minimumInterval: .zero,
            )
        }
        continuation.yield(.plan(title: "Plan"))
        await http.waitForRequests(1)
        continuation.yield(.task(task))
        await http.waitForRequests(2)
        continuation.yield(.markdown("done"))
        continuation.finish()

        #expect(try await sending.value == SlackHTTP.ts)
        var requests = await http.requests
        // The sender may take "done" before it reads the end of the input, and then appends it before an empty
        // stop. Either way, "done" is sent once, after the task update; fold that append into the stop.
        if requests.count == 4, requests[2].operationID == "chatAppendStream" {
            #expect(requests[3].fields["chunks"] == nil)
            requests[3].fields["chunks"] = requests[2].fields["chunks"]
            requests.remove(at: 2)
        }
        #expect(requests.map(\.operationID) == ["chatStartStream", "chatAppendStream", "chatStopStream"])

        let start = requests[0].fields
        #expect(start["channel"] == "C1")
        #expect(start["thread_ts"] == "1.0")
        #expect(start["recipient_user_id"] == "U1")
        #expect(start["recipient_team_id"] == "T1")
        #expect(start["task_display_mode"] == "plan")
        #expect(try requests[0].chunks() == [["type": "plan_update", "title": "Plan"]])

        #expect(try requests[1].chunks() == [[
            "type": "task_update",
            "id": "t1",
            "title": "Search",
            "status": "complete",
            "sources": [["type": "url", "text": "Docs", "url": "https://docs.slack.dev"]],
        ]])

        let stop = requests[2].fields
        #expect(stop["ts"] == SlackHTTP.ts)
        #expect(stop["session_status"] == "suspended")
        #expect(stop["blocks"]?.contains("divider") == true)
        #expect(try requests[2].chunks() == [["type": "markdown_text", "text": "done"]])
    }

    @Test
    func `omits thread_ts when streaming a top-level message`() async throws {
        let http = SlackHTTP()
        let client = await Slack(transport: http, configuration: .init(token: "xoxb-test")).client

        let ts = try await client.streamMessage(
            [Part.markdown("hi")].async,
            channel: "C1",
            minimumInterval: .zero,
        )

        #expect(ts == SlackHTTP.ts)
        let requests = await http.requests
        #expect(requests.map(\.operationID) == ["chatStartStream", "chatStopStream"])
        let start = requests[0].fields
        #expect(start["channel"] == "C1")
        #expect(start.keys.contains("thread_ts") == false)
        #expect(try requests[0].chunks() == [["type": "markdown_text", "text": "hi"]])
    }

    @Test
    func `retries a rate-limited call after Retry-After`() async throws {
        let http = SlackHTTP(rateLimitedOnce: "chatStartStream")
        let client = await Slack(transport: http, configuration: .init(token: "xoxb-test")).client

        try await client.streamMessage(
            [Part.markdown("hi")].async,
            channel: "C1",
            threadTs: "1.0",
            minimumInterval: .zero,
        )

        #expect(await http.requests.map(\.operationID) == ["chatStartStream", "chatStartStream", "chatStopStream"])
    }

    @Test(.timeLimit(.minutes(1)))
    func `stops waiting Retry-After and does not retry when Slack ends the session`() async throws {
        let http = SlackHTTP(rateLimitedOnce: "chatStartStream", retryAfter: "3600")
        let client = await Slack(transport: http, configuration: .init(token: "xoxb-test")).client
        let transport = WebAPIStreamingTransport(
            client: client,
            channel: "C1",
            threadTs: "1.0",
            recipient: nil,
            taskDisplay: .timeline,
            sessionStatus: nil,
            logger: .discarding,
        )
        let (sleeps, sleepContinuation) = AsyncStream.makeStream(of: Duration.self)
        var sender = StreamingMessageSender(transport: transport, blocks: nil, minimumInterval: .zero, logger: .discarding)
        sender.sleep = { duration in
            sleepContinuation.yield(duration)
            try await Task.sleep(for: duration)
        }
        let delivery = StreamingMessage.Delivery(sender: sender)
        let (parts, continuation) = AsyncThrowingStream.makeStream(of: Part.self)
        let sending = Task {
            try await delivery.send(parts)
        }
        continuation.yield(.markdown("hi"))
        #expect(await sleeps.first { _ in true } == .seconds(3600))
        continuation.finish(throwing: StreamingMessage.SessionStopped())

        await #expect(throws: StreamingMessage.SessionStopped()) {
            try await sending.value
        }

        #expect(await http.requests.map(\.operationID) == ["chatStartStream"])
    }

    @Test(.timeLimit(.minutes(1)), arguments: InputPath.allCases)
    func `making a streaming message sends nothing, and a stop before sending keeps it from starting`(
        path: InputPath,
    ) async throws {
        let http = SlackHTTP()
        let client = await Slack(transport: http, configuration: .init(token: "xoxb-test")).client
        let delivery = makeDelivery(client)
        #expect(await delivery.state == .ready)
        #expect(await http.requests.isEmpty)

        await delivery.notifySessionStopped()
        #expect(await http.requests.isEmpty)
        let input = ManualInput()
        await input.yield(.markdown("hi"))

        await #expect(throws: StreamingMessage.SessionStopped()) { try await send(delivery, input, through: path) }
        #expect(await http.requests.isEmpty)
        #expect(await input.readCount == 0)
        #expect(await delivery.state == .ended)
        #expect(await delivery.messageTs == nil)
    }

    @Test(.timeLimit(.minutes(1)), arguments: InputPath.allCases)
    func `a made streaming message sends the requests streamMessage sends and shows its ts`(
        path: InputPath,
    ) async throws {
        let http = SlackHTTP()
        let client = await Slack(transport: http, configuration: .init(token: "xoxb-test")).client
        let delivery = makeDelivery(client)
        let input = ManualInput()
        await input.yield(.markdown("hi"))
        await input.finish()

        #expect(try await send(delivery, input, through: path) == SlackHTTP.ts)

        let requests = await http.requests
        #expect(requests.map(\.operationID) == ["chatStartStream", "chatStopStream"])
        #expect(requests[0].fields["channel"] == "C1")
        #expect(try requests[0].chunks() == [["type": "markdown_text", "text": "hi"]])
        #expect(requests[1].fields["blocks"]?.contains("divider") == true)
        #expect(await delivery.messageTs == SlackHTTP.ts)
        #expect(await delivery.state == .ended)
    }

    @Test(.timeLimit(.minutes(1)), arguments: InputPath.allCases)
    func `a session stop through the delivery ends the closing stop's Retry-After wait after the input finishes`(
        path: InputPath,
    ) async throws {
        let http = SlackHTTP(rateLimitedOnce: "chatStopStream", retryAfter: "3600")
        let client = await Slack(transport: http, configuration: .init(token: "xoxb-test")).client
        let input = ManualInput()
        await input.yield(.markdown("hi"))
        await input.finish()
        let delivery = makeDelivery(client)
        let sending = Task {
            try await send(delivery, input, through: path)
        }
        // The rate-limited stop means the input has finished and the closing calls wait to retry.
        await http.waitForRequests(2)

        await delivery.notifySessionStopped()

        await #expect(throws: StreamingMessage.SessionStopped()) { try await sending.value }
        #expect(await http.requests.map(\.operationID) == ["chatStartStream", "chatStopStream"])
        #expect(await delivery.messageTs == SlackHTTP.ts)
        #expect(await delivery.state == .ended)
    }

    @Test(.timeLimit(.minutes(1)), arguments: InputPath.allCases)
    func `a delivery sent again throws AlreadyUsed before any request`(path: InputPath) async throws {
        let http = SlackHTTP()
        let client = await Slack(transport: http, configuration: .init(token: "xoxb-test")).client
        let delivery = makeDelivery(client)
        let input = ManualInput()
        await input.yield(.markdown("hi"))
        await input.finish()
        #expect(try await send(delivery, input, through: path) == SlackHTTP.ts)
        let requests = await http.requests.count

        let again = ManualInput()
        await again.yield(.markdown("again"))
        await #expect(throws: StreamingMessage.Delivery.AlreadyUsed()) {
            try await send(delivery, again, through: path)
        }
        #expect(await http.requests.count == requests)
        #expect(await again.readCount == 0)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [URLError.Code.networkConnectionLost, .cancelled])
    func `does not resend a request that fails in flight and stops the message without content`(
        code: URLError.Code,
    ) async throws {
        // URLError.cancelled from a task that is not cancelled is an ordinary transport failure.
        let http = SlackHTTP(throwing: "chatAppendStream", error: URLError(code))
        let client = await Slack(transport: http, configuration: .init(token: "xoxb-test")).client
        let (parts, continuation) = AsyncStream.makeStream(of: Part.self)
        let sending = Task {
            try await client.streamMessage(parts, channel: "C1", blocks: [.divider(DividerBlock())], minimumInterval: .zero)
        }
        continuation.yield(.markdown("first"))
        await http.waitForRequests(1)
        continuation.yield(.markdown(" second"))

        let error = await #expect(throws: ClientError.self) { try await sending.value }
        #expect((error?.underlyingError as? URLError)?.code == code)
        continuation.finish()

        let requests = await http.requests
        #expect(requests.map(\.operationID) == ["chatStartStream", "chatAppendStream", "chatStopStream"])
        #expect(try requests[1].chunks() == [["type": "markdown_text", "text": " second"]])
        #expect(requests[2].fields["chunks"] == nil)
        #expect(requests[2].fields["blocks"] == nil)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["chatStartStream", "chatAppendStream"], InputPath.allCases)
    func `abandons a request in flight when the sending task is cancelled and stops only a message with a ts`(
        method: String,
        path: InputPath,
    ) async throws {
        // The paused request reaches the server, which throws on release like an HTTP client abandoning it.
        let http = SlackHTTP(pausing: method)
        let client = await Slack(transport: http, configuration: .init(token: "xoxb-test")).client
        let input = ManualInput()
        await input.yield(.markdown("first"))
        let sending = Task { try await streamMessage(client, input, through: path) }
        await http.waitForRequests(1)
        if method == "chatAppendStream" {
            await input.yield(.markdown(" second"))
            await http.waitForRequests(2)
        }
        await input.yield(.markdown(" unsent"))
        sending.cancel()
        await http.release()
        // The cleanup, if any, happens while the input is still idle; it ignores cancellation, so end it.
        await http.waitForRequests(method == "chatStartStream" ? 1 : 3)
        await input.finish()

        let error = await #expect(throws: ClientError.self) { try await sending.value }
        #expect(error?.underlyingError is CancellationError)
        #expect(await http.pausedRequestWasCancelled)
        let requests = await http.requests
        if method == "chatStartStream" {
            // Slack may have posted the message, but its ts is unknown, so there is nothing to stop.
            #expect(requests.map(\.operationID) == ["chatStartStream"])
        } else {
            #expect(requests.map(\.operationID) == ["chatStartStream", "chatAppendStream", "chatStopStream"])
            #expect(requests[2].fields["ts"] == SlackHTTP.ts)
            #expect(requests[2].fields["chunks"] == nil)
            #expect(requests[2].fields["blocks"] == nil)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func `rethrows URLError.cancelled from a request abandoned on cancellation`() async throws {
        let http = SlackHTTP(pausing: "chatAppendStream", abandonedWith: URLError(.cancelled))
        let client = await Slack(transport: http, configuration: .init(token: "xoxb-test")).client
        let input = ManualInput()
        await input.yield(.markdown("first"))
        let sending = Task { try await streamMessage(client, input, through: .sendable) }
        await http.waitForRequests(1)
        await input.yield(.markdown(" second"))
        await http.waitForRequests(2)
        sending.cancel()
        await http.release()
        await http.waitForRequests(3)
        await input.finish()

        let error = await #expect(throws: ClientError.self) { try await sending.value }
        #expect((error?.underlyingError as? URLError)?.code == .cancelled)
        #expect(await http.requests.map(\.operationID) == ["chatStartStream", "chatAppendStream", "chatStopStream"])
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["chatStartStream", "chatAppendStream"], InputPath.allCases)
    func `ends a Retry-After wait on cancellation without resending its parts`(
        method: String,
        path: InputPath,
    ) async throws {
        let http = SlackHTTP(rateLimitedOnce: method, retryAfter: "3600")
        let waits = Waits()
        let delivery = await rateLimitedDelivery(http, waits: waits)
        let input = ManualInput()
        await input.yield(.markdown("first"))
        let sending = Task {
            switch path {
            case .sendable:
                try await delivery.send(input)
            case .callerIsolated:
                try await delivery.send(NotSendable(input))
            }
        }
        if method == "chatAppendStream" {
            await http.waitForRequests(1)
            await input.yield(.markdown(" second"))
        }
        await waits.waitFor(1)
        sending.cancel()
        await http.waitForRequests(method == "chatStartStream" ? 1 : 3)
        await input.finish()

        await #expect(throws: CancellationError.self) { try await sending.value }
        let requests = await http.requests
        if method == "chatStartStream" {
            // Slack rejected the start, so there is no message: no retry and no stop.
            #expect(requests.map(\.operationID) == ["chatStartStream"])
        } else {
            #expect(requests.map(\.operationID) == ["chatStartStream", "chatAppendStream", "chatStopStream"])
            #expect(requests[2].fields["chunks"] == nil)
            #expect(requests[2].fields["blocks"] == nil)
        }
        // Only the cancelled Retry-After wait: the cleanup stop does not wait for the rate limit to pass.
        #expect(await waits.durations == [.seconds(3600)])
    }

    @Test(.timeLimit(.minutes(1)))
    func `makes the cleanup stop once without waiting when Slack rate limits it`() async throws {
        let http = SlackHTTP(rateLimitedOnce: "chatStopStream", retryAfter: "3600", throwing: "chatAppendStream")
        let waits = Waits(blocksFirstWait: false)
        let delivery = await rateLimitedDelivery(http, waits: waits)
        let (parts, continuation) = AsyncStream.makeStream(of: Part.self)
        let sending = Task { try await delivery.send(parts) }
        continuation.yield(.markdown("first"))
        await http.waitForRequests(1)
        continuation.yield(.markdown(" second"))

        // The append's error, not the rate-limited cleanup's.
        let error = await #expect(throws: ClientError.self) { try await sending.value }
        #expect((error?.underlyingError as? URLError)?.code == .networkConnectionLost)
        continuation.finish()
        #expect(await http.requests.map(\.operationID) == ["chatStartStream", "chatAppendStream", "chatStopStream"])
        #expect(await waits.durations.isEmpty)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func `reports a failed cleanup stop to the logger the caller passes`(throughFactory: Bool) async throws {
        let http = SlackHTTP(failing: "chatStopStream", code: "message_not_in_streaming_state", throwing: "chatAppendStream")
        let client = await Slack(transport: http, configuration: .init(token: "xoxb-test")).client
        let log = LogRecorder(metadata: ["request": "R1"])

        // The append's error, not the cleanup stop's.
        let error = await #expect(throws: ClientError.self) {
            try await sendFailingAppend(client, http, logger: log.logger, throughFactory: throughFactory)
        }
        #expect((error?.underlyingError as? URLError)?.code == .networkConnectionLost)
        #expect(await http.requests.map(\.operationID) == ["chatStartStream", "chatAppendStream", "chatStopStream"])
        // The caller's metadata is kept, and the warning names the message without its content or the request.
        let entries = await log.entries()
        #expect(entries.map(\.level) == [.warning])
        #expect(entries.first?.metadata == [
            "request": "R1",
            "slack.channel": "C1",
            "slack.method": "chat.stopStream",
            "slack.message_ts": SlackHTTP.ts,
            "error.type": "SlackClient.StreamingMessage.Error",
            "slack.error": "message_not_in_streaming_state",
        ])
    }

    @Test(.timeLimit(.minutes(1)))
    func `logs the delivery's channel without modifying the caller's logger`() async throws {
        let http = SlackHTTP(failing: "chatStopStream", code: "message_not_in_streaming_state", throwing: "chatAppendStream")
        let client = await Slack(transport: http, configuration: .init(token: "xoxb-test")).client
        let log = LogRecorder(metadata: ["slack.channel": "caller"])

        await #expect(throws: ClientError.self) {
            try await sendFailingAppend(client, http, logger: log.logger, throughFactory: false)
        }
        #expect(await log.entries().map { $0.metadata["slack.channel"] } == ["C1"])
        #expect(log.logger[metadataKey: "slack.channel"] == "caller")
    }

    @Test
    func `throws StreamingMessage.Error when Slack answers ok false`() async throws {
        let http = SlackHTTP(failing: "chatStartStream", code: "not_in_channel")
        let client = await Slack(transport: http, configuration: .init(token: "xoxb-test")).client

        await #expect(throws: StreamingMessage.Error(method: "chat.startStream", code: "not_in_channel")) {
            try await client.streamMessage([Part.markdown("hi")].async, channel: "C1", threadTs: "1.0")
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [
        ("content_dropped", "content_dropped"),
        ("first_code, second_code", "first_code,second_code"),
        ("first_code, private message text, second_code", "first_code,second_code"),
        ("", nil),
        ("private message text", nil),
    ] as [(String, String?)])
    func `reports streaming warnings once per successful call without logging free text`(warning: String, expected: String?) async throws {
        let http = SlackHTTP(warning: warning)
        let client = await Slack(transport: http).client
        let log = LogRecorder()
        let (parts, continuation) = AsyncStream.makeStream(of: Part.self)
        let sending = Task {
            try await client.streamMessage(parts, channel: "C1", minimumInterval: .zero, logger: log.logger)
        }
        continuation.yield(.markdown("first"))
        await http.waitForRequests(1)
        continuation.yield(.markdown("second"))
        await http.waitForRequests(2)
        continuation.finish()
        #expect(try await sending.value == SlackHTTP.ts)

        let entries = await log.entries()
        if warning.isEmpty {
            #expect(entries.isEmpty)
            return
        }
        #expect(entries.map { $0.metadata["slack.method"] } == ["chat.startStream", "chat.appendStream", "chat.stopStream"])
        for entry in entries {
            #expect(entry.level == .warning)
            #expect(entry.metadata["slack.channel"] == "C1")
            #expect(entry.metadata["slack.message_ts"] == SlackHTTP.ts)
            #expect(entry.metadata["slack.warning"] == expected)
            #expect(!String(describing: entry).contains("private message text"))
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["chat.appendStream", "chat.stopStream"])
    func `preserves a stream length error and attempts one empty cleanup stop`(method: String) async throws {
        let append = method == "chat.appendStream"
        let http = SlackHTTP(failing: append ? "chatAppendStream" : "chatStopStream", code: "msg_too_long")
        let client = await Slack(transport: http).client
        await #expect(throws: StreamingMessage.Error(method: method, code: "msg_too_long")) {
            if append {
                try await sendFailingAppend(client, http, logger: .discarding, throughFactory: false)
            } else {
                _ = try await client.streamMessage([Part.markdown("first")].async, channel: "C1", minimumInterval: .zero, logger: .discarding)
            }
        }
        let requests = await http.requests
        #expect(requests.map(\.operationID) == ["chatStartStream", append ? "chatAppendStream" : "chatStopStream", "chatStopStream"])
        #expect(requests.last?.fields["chunks"] == nil)
        #expect(requests.last?.fields["blocks"] == nil)
    }

    @Test(arguments: [300, 12000, 12001])
    func `task details and output preserve up to 12000 characters each`(length: Int) throws {
        let text = String(repeating: "x", count: length)
        let container = try #require(try WebAPIStreamingTransport.container(for: [
            .task(.init(id: "t1", title: "Search", status: .complete, details: text, output: text)),
        ]))
        let task = try #require(container.value.first as? [String: (any Sendable)?])
        let expected = length <= 12000 ? text : String(repeating: "x", count: 11999) + "…"
        #expect(task["details"] as? String == expected)
        #expect(task["output"] as? String == expected)
    }

    @Test(arguments: ["\r\n", "😀", "e\u{301}"])
    func `task text respects UTF-16 limits without splitting characters`(pair: String) throws {
        let exact = String(repeating: pair, count: 6000)
        let container = try #require(try WebAPIStreamingTransport.container(for: [
            .task(.init(id: "t1", title: "Search", status: .complete, details: exact, output: exact + "x")),
        ]))
        let task = try #require(container.value.first as? [String: (any Sendable)?])
        #expect(task["details"] as? String == exact)
        #expect(task["output"] as? String == exact.dropLast() + "…")
    }

    @Test
    func `truncates task and plan titles to 256 characters`() throws {
        let long = String(repeating: "a", count: 300)
        let container = try #require(try WebAPIStreamingTransport.container(for: [
            .task(.init(id: "t1", title: long, status: .error)),
            .plan(title: long),
        ]))
        let objects = container.value.compactMap { $0 as? [String: (any Sendable)?] }
        try #require(objects.count == 2)
        for object in objects {
            let value = try #require(object["title"] as? String)
            #expect(value.count == 256)
            #expect(value.hasSuffix("…"))
        }
    }
}

/// Streams `input` into C1 with a closing divider, through the `streamMessage` overload that `path` names.
private func streamMessage(
    _ client: some APIProtocol,
    _ input: ManualInput,
    through path: InputPath,
) async throws -> String {
    let blocks: [Block] = [.divider(DividerBlock())]
    switch path {
    case .sendable:
        return try await client.streamMessage(input, channel: "C1", blocks: blocks, minimumInterval: .zero)
    case .callerIsolated:
        return try await client.streamMessage(NotSendable(input), channel: "C1", blocks: blocks, minimumInterval: .zero)
    }
}

/// Streams two parts into C1 so that the second goes out with `chat.appendStream`, through `makeStreamingMessage`
/// or `streamMessage`.
private func sendFailingAppend(
    _ client: some APIProtocol,
    _ http: SlackHTTP,
    logger: Logger,
    throughFactory: Bool,
) async throws {
    let (parts, continuation) = AsyncStream.makeStream(of: StreamingMessage.Part.self)
    defer { continuation.finish() }
    let sending = Task {
        if throughFactory {
            try await client.makeStreamingMessage(channel: "C1", minimumInterval: .zero, logger: logger).send(parts)
        } else {
            try await client.streamMessage(parts, channel: "C1", minimumInterval: .zero, logger: logger)
        }
    }
    continuation.yield(.markdown("first"))
    await http.waitForRequests(1)
    continuation.yield(.markdown(" second"))
    _ = try await sending.value
}

/// A message into C1 with a closing divider, made like the one `streamMessage(_:_:through:)` streams.
private func makeDelivery(_ client: some APIProtocol) -> StreamingMessage.Delivery {
    client.makeStreamingMessage(channel: "C1", blocks: [.divider(DividerBlock())], minimumInterval: .zero)
}

/// Sends `input` with `delivery`, through the `send` overload that `path` names.
private func send(
    _ delivery: StreamingMessage.Delivery,
    _ input: ManualInput,
    through path: InputPath,
) async throws -> String {
    switch path {
    case .sendable:
        try await delivery.send(input)
    case .callerIsolated:
        try await delivery.send(NotSendable(input))
    }
}

/// A message that streams through `http`, ends with a divider, and waits through `waits`.
private func rateLimitedDelivery(
    _ http: SlackHTTP,
    waits: Waits,
) async -> StreamingMessage.Delivery {
    let client = await Slack(transport: http, configuration: .init(token: "xoxb-test")).client
    let transport = WebAPIStreamingTransport(
        client: client,
        channel: "C1",
        threadTs: "1.0",
        recipient: nil,
        taskDisplay: .timeline,
        sessionStatus: nil,
        logger: .discarding,
    )
    var sender = StreamingMessageSender(
        transport: transport,
        blocks: [.divider(DividerBlock())],
        minimumInterval: .zero,
        logger: .discarding,
    )
    sender.sleep = { try await waits.sleep(for: $0) }
    return StreamingMessage.Delivery(sender: sender)
}

/// Records the sender's waits. Only the first wait takes its time, until the task is cancelled, unless
/// `blocksFirstWait` is `false`; later waits return at once.
private actor Waits {
    private(set) var durations: [Duration] = []
    private let blocksFirstWait: Bool
    private var waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    init(blocksFirstWait: Bool = true) {
        self.blocksFirstWait = blocksFirstWait
    }

    func sleep(for duration: Duration) async throws {
        durations.append(duration)
        for waiter in waiters where waiter.count <= durations.count {
            waiter.continuation.resume()
        }
        waiters.removeAll { $0.count <= durations.count }
        if blocksFirstWait, durations.count == 1 {
            try await Task.sleep(for: duration)
        }
    }

    func waitFor(_ count: Int) async {
        guard durations.count < count else { return }
        await withCheckedContinuation { waiters.append((count, $0)) }
    }
}

extension Array where Element: Sendable {
    fileprivate var async: AsyncStream<Element> {
        AsyncStream { continuation in
            forEach { continuation.yield($0) }
            continuation.finish()
        }
    }
}

/// Answers the streaming methods like Slack and records the form-encoded requests.
private actor SlackHTTP: ClientTransport {
    struct Request {
        var operationID: String
        var fields: [String: String]

        /// The `chunks` field, decoded from the JSON string the form encoding puts there.
        func chunks() throws -> NSArray {
            let json = try #require(fields["chunks"])
            return try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSArray)
        }
    }

    static let ts = "1700000000.000100"

    private(set) var requests: [Request] = []
    /// Whether the paused request's task was cancelled by the time the test released it.
    private(set) var pausedRequestWasCancelled = false
    private var rateLimitedOnce: String?
    private let retryAfter: String
    private let warning: String?
    private let failing: (operationID: String, code: String)?
    private let throwing: String?
    private let thrownError: URLError
    private var pausing: String?
    private let abandonmentError: any Error
    private var pausedRequest: CheckedContinuation<Void, Never>?
    private var isReleased = false
    private var waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    /// Creates a transport that rate limits the first `rateLimitedOnce` request, answers `failing` requests with
    /// `"ok": false`, and throws `error` for `throwing` requests after recording them, like a connection lost in
    /// flight.
    ///
    /// The first `pausing` request is answered only once the test calls ``release()``, whether or not its task is
    /// cancelled, so a test never depends on cancellation to resume it. If its task was cancelled by then, it
    /// throws `abandonedWith` instead, like an HTTP client that abandons a request Slack has already received.
    init(
        rateLimitedOnce: String? = nil,
        retryAfter: String = "0",
        warning: String? = nil,
        failing operationID: String? = nil,
        code: String = "",
        throwing throwingOperationID: String? = nil,
        error: URLError = URLError(.networkConnectionLost),
        pausing pausedOperationID: String? = nil,
        abandonedWith abandonmentError: any Error = CancellationError(),
    ) {
        self.rateLimitedOnce = rateLimitedOnce
        self.retryAfter = retryAfter
        self.warning = warning
        failing = operationID.map { ($0, code) }
        throwing = throwingOperationID
        thrownError = error
        pausing = pausedOperationID
        self.abandonmentError = abandonmentError
    }

    func waitForRequests(_ count: Int) async {
        guard requests.count < count else { return }
        await withCheckedContinuation { waiters.append((count, $0)) }
    }

    /// Answers the paused request, or the next one if it has not arrived yet.
    func release() {
        isReleased = true
        pausedRequest?.resume()
        pausedRequest = nil
    }

    func send(
        _: HTTPRequest,
        body: HTTPBody?,
        baseURL _: URL,
        operationID: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var form = ""
        if let body {
            form = try await String(collecting: body, upTo: .max)
        }
        requests.append(Request(operationID: operationID, fields: Self.fields(of: form)))
        for waiter in waiters where waiter.count <= requests.count {
            waiter.continuation.resume()
        }
        waiters.removeAll { $0.count <= requests.count }

        if pausing == operationID {
            pausing = nil
            if !isReleased {
                await withCheckedContinuation { pausedRequest = $0 }
            }
            if Task.isCancelled {
                pausedRequestWasCancelled = true
                throw abandonmentError
            }
        }
        if throwing == operationID {
            throw thrownError
        }
        if rateLimitedOnce == operationID {
            rateLimitedOnce = nil
            var response = HTTPResponse(status: .tooManyRequests)
            response.headerFields[HTTPField.Name("Retry-After")!] = retryAfter
            return (response, nil)
        }
        if let failing, failing.operationID == operationID {
            return Self.json(#"{"ok":false,"error":"\#(failing.code)"}"#)
        }
        var result: [String: Any] = ["ok": true, "channel": "C1", "ts": Self.ts]
        result["warning"] = warning
        return try Self.json(String(decoding: JSONSerialization.data(withJSONObject: result), as: UTF8.self))
    }

    private static func json(_ body: String) -> (HTTPResponse, HTTPBody?) {
        var response = HTTPResponse(status: .ok)
        response.headerFields[.contentType] = "application/json"
        return (response, HTTPBody(body))
    }

    private static func fields(of form: String) -> [String: String] {
        var fields: [String: String] = [:]
        for pair in form.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map {
                $0.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? ""
            }
            fields[parts[0]] = parts.count > 1 ? parts[1] : ""
        }
        return fields
    }
}
