import Foundation
import HTTPTypes
import OpenAPIRuntime
import SlackWebhook
import Testing

struct IncomingWebhookClientTests {
    private let url = URL(string: "https://hooks.slack.com/services/T0/B0/secret")!

    @Test
    func `sends the message as JSON to the webhook URL`() async throws {
        let transport = RecordingTransport(response: .init(status: .ok), body: "ok")
        let client = IncomingWebhookClient(url: url, transport: transport)

        try await client.send(
            text: "Deploy finished",
            blocks: [.section(SectionBlock(text: TextObject(type: .mrkdwn, text: "*Deploy* finished")))],
            threadTs: "1700000000.000100",
            unfurlLinks: false,
            unfurlMedia: true,
        )

        let sent = try #require(await transport.requests.first)
        #expect(await transport.requests.count == 1)
        #expect(sent.request.method == .post)
        #expect(sent.request.headerFields[.contentType] == "application/json")
        #expect(sent.request.headerFields[.contentLength] == String(sent.body.count))
        #expect(sent.baseURL.absoluteString == "https://hooks.slack.com")
        #expect(sent.request.path == "/services/T0/B0/secret")
        try expectJSON(sent.body, equals: """
        {
          "text": "Deploy finished",
          "blocks": [{"type": "section", "text": {"type": "mrkdwn", "text": "*Deploy* finished"}}],
          "thread_ts": "1700000000.000100",
          "unfurl_links": false,
          "unfurl_media": true
        }
        """)
    }

    @Test
    func `leaves out the options that are not set`() async throws {
        let transport = RecordingTransport(response: .init(status: .ok), body: "ok")

        try await IncomingWebhookClient(url: url, transport: transport).send(text: "Hello")

        let sent = try #require(await transport.requests.first)
        try expectJSON(sent.body, equals: #"{"text": "Hello"}"#)
    }

    @Test
    func `throws the status and error text of a rejected message`() async {
        let transport = RecordingTransport(response: .init(status: .notFound), body: "no_team")

        await #expect(throws: IncomingWebhookError(statusCode: 404, message: "no_team")) {
            try await IncomingWebhookClient(url: url, transport: transport).send(text: "Hello")
        }
    }

    @Test
    func `throws the retry delay of a rate limited message`() async {
        let response = HTTPResponse(status: .tooManyRequests, headerFields: [.retryAfter: "30"])
        let transport = RecordingTransport(response: response, body: "rate_limited")

        await #expect(
            throws: IncomingWebhookError(statusCode: 429, message: "rate_limited", retryAfter: .seconds(30)),
        ) {
            try await IncomingWebhookClient(url: url, transport: transport).send(text: "Hello")
        }
    }

    @Test
    func `keeps the encoded path and query of the webhook URL`() async throws {
        let transport = RecordingTransport(response: .init(status: .ok), body: "ok")
        let url = try #require(URL(string: "http://localhost:8080/a%2Fb?x=1%202"))

        try await IncomingWebhookClient(url: url, transport: transport).send(text: "デプロイ完了 🎉")

        let sent = try #require(await transport.requests.first)
        #expect(sent.baseURL.absoluteString == "http://localhost:8080")
        #expect(sent.request.path == "/a%2Fb?x=1%202")
        #expect(sent.request.headerFields[.contentLength] == String(sent.body.count))
    }

    @Test(arguments: ["<html></html>", nil])
    func `throws when a 200 response is not Slack's confirmation`(body: String?) async {
        let transport = RecordingTransport(response: .init(status: .ok), body: body)

        await #expect(throws: IncomingWebhookError(statusCode: 200, message: body ?? "")) {
            try await IncomingWebhookClient(url: url, transport: transport).send(text: "Hello")
        }
    }

    @Test
    func `throws for a status other than 200 even if the text is ok`() async {
        let transport = RecordingTransport(response: .init(status: .internalServerError), body: "ok")

        await #expect(throws: IncomingWebhookError(statusCode: 500, message: "ok")) {
            try await IncomingWebhookClient(url: url, transport: transport).send(text: "Hello")
        }
    }

    @Test(arguments: ["-5", "1.5", "Fri, 01 Jan 2027 00:00:00 GMT"])
    func `ignores a retry delay that is not a number of seconds`(value: String) async {
        let response = HTTPResponse(status: .tooManyRequests, headerFields: [.retryAfter: value])
        let transport = RecordingTransport(response: response, body: "rate_limited")

        await #expect(throws: IncomingWebhookError(statusCode: 429, message: "rate_limited")) {
            try await IncomingWebhookClient(url: url, transport: transport).send(text: "Hello")
        }
    }

    @Test
    func `keeps only the start of a long response`() async {
        let transport = RecordingTransport(
            response: .init(status: .badGateway),
            body: String(repeating: "a", count: 5000),
        )

        await #expect(throws: IncomingWebhookError(statusCode: 502, message: String(repeating: "a", count: 1024))) {
            try await IncomingWebhookClient(url: url, transport: transport).send(text: "Hello")
        }
    }

    @Test
    func `keeps the status and retry delay when the body of a failure can't be read`() async {
        let response = HTTPResponse(status: .tooManyRequests, headerFields: [.retryAfter: "30"])
        let transport = RecordingTransport(response: response, body: unreadableBody)

        await #expect(throws: IncomingWebhookError(statusCode: 429, message: "", retryAfter: .seconds(30))) {
            try await IncomingWebhookClient(url: url, transport: transport).send(text: "Hello")
        }
    }

    @Test
    func `throws the transport's error when the body of a 200 response can't be read`() async {
        let transport = RecordingTransport(response: .init(status: .ok), body: unreadableBody)

        await #expect(throws: ConnectionLost.self) {
            try await IncomingWebhookClient(url: url, transport: transport).send(text: "Hello")
        }
    }

    @Test
    func `throws a cancellation error when cancelled while reading the body`() async {
        let transport = RecordingTransport(response: .init(status: .tooManyRequests), body: unreadableBody)
        let client = IncomingWebhookClient(url: url, transport: transport)

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await client.send(text: "Hello")
        }

        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test
    func `describes the status and the response`() {
        let error: any Error = IncomingWebhookError(statusCode: 404, message: "no_team")

        #expect(error.localizedDescription == "Slack did not confirm the webhook message (HTTP 404): no_team")
    }

    private var unreadableBody: HTTPBody {
        HTTPBody(
            AsyncThrowingStream<HTTPBody.ByteChunk, any Error> { $0.finish(throwing: ConnectionLost()) },
            length: .unknown,
            iterationBehavior: .single,
        )
    }

    private func expectJSON(_ data: Data, equals expected: String) throws {
        let actual = try JSONDecoder().decode(OpenAPIValueContainer.self, from: data)
        #expect(try actual == JSONDecoder().decode(OpenAPIValueContainer.self, from: Data(expected.utf8)))
    }
}

private struct ConnectionLost: Error {}

private actor RecordingTransport: ClientTransport {
    struct Request {
        var request: HTTPRequest
        var body: Data
        var baseURL: URL
    }

    private(set) var requests: [Request] = []
    private let response: HTTPResponse
    private let body: HTTPBody?

    init(response: HTTPResponse, body: HTTPBody?) {
        self.response = response
        self.body = body
    }

    init(response: HTTPResponse, body: String?) {
        self.init(response: response, body: body.map { HTTPBody($0) })
    }

    func send(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID _: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let data = if let body {
            try await Data(collecting: body, upTo: .max)
        } else {
            Data()
        }
        requests.append(Request(request: request, body: data, baseURL: baseURL))
        return (response, self.body)
    }
}
