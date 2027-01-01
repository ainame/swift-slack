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

    private func expectJSON(_ data: Data, equals expected: String) throws {
        let actual = try JSONDecoder().decode(OpenAPIValueContainer.self, from: data)
        #expect(try actual == JSONDecoder().decode(OpenAPIValueContainer.self, from: Data(expected.utf8)))
    }
}

private actor RecordingTransport: ClientTransport {
    struct Request {
        var request: HTTPRequest
        var body: Data
        var baseURL: URL
    }

    private(set) var requests: [Request] = []
    private let response: HTTPResponse
    private let body: String

    init(response: HTTPResponse, body: String) {
        self.response = response
        self.body = body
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
        return (response, HTTPBody(self.body))
    }
}
