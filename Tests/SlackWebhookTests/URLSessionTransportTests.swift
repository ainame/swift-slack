import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import SlackWebhook
import Testing

struct URLSessionTransportTests {
    @Test
    func `maps the request and the response`() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RequestEchoingRateLimitedWebhook.self]
        let client = try IncomingWebhookClient(
            url: #require(URL(string: "https://hooks.slack.com/services/T0/B0/secret")),
            transport: URLSessionTransport(session: URLSession(configuration: configuration)),
        )

        await #expect(
            throws: IncomingWebhookError(
                statusCode: 429,
                message: "POST https://hooks.slack.com/services/T0/B0/secret application/json",
                retryAfter: .seconds(30),
            ),
        ) {
            try await client.send(text: "Hello")
        }
    }
}

private final class RequestEchoingRateLimitedWebhook: URLProtocol {
    override class func canInit(with _: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let summary = [
            request.httpMethod,
            request.url?.absoluteString,
            request.value(forHTTPHeaderField: "Content-Type"),
        ].compactMap(\.self).joined(separator: " ")
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 429,
            httpVersion: "HTTP/1.1",
            headerFields: ["Retry-After": "30"],
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(summary.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
