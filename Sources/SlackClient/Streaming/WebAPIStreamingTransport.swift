#if WebAPI_Chat
import Foundation
import Logging
import OpenAPIRuntime
import SlackBlockKit

/// Streams one message through the generated Web API methods.
///
/// A call that Slack rate limits (HTTP 429) is retried after its `Retry-After` delay, up to three attempts,
/// unless the task is cancelled or Slack has ended the session meanwhile. Requests run in the caller's task, so
/// cancelling it may abandon a request that has already reached Slack. Other failed requests are not retried.
struct WebAPIStreamingTransport: StreamingMessageTransport {
    let client: any APIProtocol
    let channel: String
    /// The thread to reply in, or `nil` to omit `thread_ts` and stream a top-level message.
    let threadTs: String?
    let recipient: StreamingMessage.Recipient?
    let taskDisplay: StreamingMessage.TaskDisplay
    let sessionStatus: String?
    let logger: Logger

    static let maximumAttempts = 3

    func start(chunks: [StreamingMessage.Part], stopSignal: SessionStopSignal) async throws -> String {
        let body = try Operations.ChatStartStream.Input.Body.json(.init(
            channel: channel,
            chunks: Self.container(for: chunks),
            threadTs: threadTs,
            recipientUserId: recipient?.userId,
            recipientTeamId: recipient?.teamId,
            taskDisplayMode: taskDisplay.rawValue,
        ))
        let response = try await retryingRateLimits(stopSignal: stopSignal) {
            try await client.chatStartStream(body: body)
        } rateLimited: {
            if case let .undocumented(429, payload) = $0 {
                payload
            } else {
                nil
            }
        }.ok.body.json
        try check("chat.startStream", ok: response.ok, error: response.error, warning: response.warning, ts: response.ts)
        guard let ts = response.ts else {
            throw StreamingMessage.Error(method: "chat.startStream", code: "missing_ts")
        }
        return ts
    }

    func append(ts: String, chunks: [StreamingMessage.Part], stopSignal: SessionStopSignal) async throws {
        let body = try Operations.ChatAppendStream.Input.Body.json(.init(
            channel: channel,
            chunks: Self.container(for: chunks),
            ts: ts,
        ))
        let response = try await retryingRateLimits(stopSignal: stopSignal) {
            try await client.chatAppendStream(body: body)
        } rateLimited: {
            if case let .undocumented(429, payload) = $0 {
                payload
            } else {
                nil
            }
        }.ok.body.json
        try check("chat.appendStream", ok: response.ok, error: response.error, warning: response.warning, ts: ts)
    }

    func stop(
        ts: String,
        chunks: [StreamingMessage.Part],
        blocks: [Block]?,
        stopSignal: SessionStopSignal,
    ) async throws {
        let body = try Operations.ChatStopStream.Input.Body.json(.init(
            channel: channel,
            chunks: Self.container(for: chunks),
            ts: ts,
            blocks: blocks,
            sessionStatus: sessionStatus,
        ))
        let response = try await retryingRateLimits(stopSignal: stopSignal) {
            try await client.chatStopStream(body: body)
        } rateLimited: {
            if case let .undocumented(429, payload) = $0 {
                payload
            } else {
                nil
            }
        }.ok.body.json
        try check("chat.stopStream", ok: response.ok, error: response.error, warning: response.warning, ts: ts)
    }

    /// Makes a single attempt: a rate-limited answer throws instead of waiting out its `Retry-After`.
    func stopOnce(ts: String, stopSignal: SessionStopSignal) async throws {
        try await stopSignal.check()
        let body = Operations.ChatStopStream.Input.Body.json(.init(
            channel: channel, ts: ts, sessionStatus: sessionStatus,
        ))
        let response = try await client.chatStopStream(body: body).ok.body.json
        try check("chat.stopStream", ok: response.ok, error: response.error, warning: response.warning, ts: ts)
    }

    /// Repeats `call` while `rateLimited` finds a 429 response, waiting the seconds in its `Retry-After`.
    ///
    /// Each attempt runs in the caller's task, so cancelling it can abandon the request. Once `stopSignal` is
    /// raised, the wait ends and no retry starts. When the task is cancelled, the wait ends and
    /// `CancellationError` is thrown instead of retrying. Other failures are thrown without a retry, because a
    /// request that failed in flight may already have reached Slack.
    private func retryingRateLimits<Output>(
        stopSignal: SessionStopSignal,
        _ call: () async throws -> Output,
        rateLimited: (Output) -> UndocumentedPayload?,
    ) async throws -> Output {
        var attempt = 1
        while true {
            try await stopSignal.check()
            try Task.checkCancellation()
            let output = try await call()
            guard let payload = rateLimited(output), attempt < Self.maximumAttempts else { return output }
            let retryAfter = payload.headerFields
                .first { $0.name.canonicalName == "retry-after" }
                .flatMap { Int($0.value) }
            try await stopSignal.sleep(for: .seconds(retryAfter ?? 1))
            try Task.checkCancellation()
            attempt += 1
        }
    }

    /// Swift Slack decodes `"ok": false` responses without throwing, so streaming checks them itself.
    private func check(_ method: String, ok: Bool, error: String?, warning: String?, ts: String?) throws {
        guard ok else {
            throw StreamingMessage.Error(method: method, code: error ?? "unknown_error")
        }

        // Slack can accept a call but drop excess tasks or blocks. Never log free-form response text.
        guard let warning, !warning.isEmpty else { return }
        var metadata: Logger.Metadata = ["slack.method": "\(method)"]
        if let ts {
            metadata["slack.message_ts"] = "\(ts)"
        }
        let codes = warning.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.wholeMatch(of: /[a-z][a-z0-9_]{0,63}/) != nil }
        if !codes.isEmpty {
            metadata["slack.warning"] = .string(codes.joined(separator: ","))
        }
        logger.warning("Slack returned a streaming warning. Some content may have been omitted.", metadata: metadata)
    }

    /// Converts parts to the untyped container the generated request bodies take, or `nil` when empty.
    ///
    /// slack-api-ref declares `chunks` as an array without an item schema, so the generated bodies take an
    /// `OpenAPIArrayContainer`.
    static func container(for parts: [StreamingMessage.Part]) throws -> OpenAPIArrayContainer? {
        guard !parts.isEmpty else { return nil }
        return try JSONDecoder().decode(
            OpenAPIArrayContainer.self,
            from: JSONEncoder().encode(parts.map(Chunk.init)),
        )
    }
}

/// The JSON object for one part in a `chunks` array.
private struct Chunk: Encodable {
    private static let titleLimit = 256
    /// Slack leaves an oversized details or output field out of the rendered task.
    private static let taskTextLimit = 12000

    let part: StreamingMessage.Part

    private enum CodingKeys: String, CodingKey {
        case type
        case text
        case id
        case title
        case status
        case details
        case output
        case sources
        case blocks
        case url
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch part {
        case let .markdown(text):
            try container.encode("markdown_text", forKey: .type)
            try container.encode(text, forKey: .text)
        case let .task(task):
            try container.encode("task_update", forKey: .type)
            try container.encode(task.id, forKey: .id)
            try container.encode(Self.truncated(task.title, to: Self.titleLimit), forKey: .title)
            try container.encode(task.status.rawValue, forKey: .status)
            try container.encodeIfPresent(task.details.map { Self.truncated($0, to: Self.taskTextLimit) }, forKey: .details)
            try container.encodeIfPresent(task.output.map { Self.truncated($0, to: Self.taskTextLimit) }, forKey: .output)
            if let sources = task.sources {
                var array = container.nestedUnkeyedContainer(forKey: .sources)
                for source in sources {
                    var object = array.nestedContainer(keyedBy: CodingKeys.self)
                    try object.encode("url", forKey: .type)
                    try object.encode(source.text, forKey: .text)
                    try object.encode(source.url, forKey: .url)
                }
            }
        case let .plan(title):
            try container.encode("plan_update", forKey: .type)
            try container.encode(Self.truncated(title, to: Self.titleLimit), forKey: .title)
        case let .blocks(blocks):
            try container.encode("blocks", forKey: .type)
            try container.encode(blocks, forKey: .blocks)
        }
    }

    private static func truncated(_ value: String, to limit: Int) -> String {
        // Budget UTF-16 units like markdown batching, but keep whole characters before the ellipsis.
        let units = value.utf16
        guard let boundary = units.index(units.startIndex, offsetBy: limit, limitedBy: units.endIndex),
              boundary != units.endIndex else { return value }
        let end = value.indices.prefix { $0 < boundary }.last ?? value.startIndex
        return value[..<end] + "…"
    }
}
#endif
