import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HTTPTypes
import OpenAPIRuntime

struct URLSessionTransport: ClientTransport {
    var session: URLSession = .shared

    func send(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID _: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        guard let url = URL(string: baseURL.absoluteString + (request.path ?? "")) else { throw URLError(.badURL) }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = request.method.rawValue
        for field in request.headerFields {
            urlRequest.setValue(field.value, forHTTPHeaderField: field.name.rawName)
        }
        if let body {
            urlRequest.httpBody = try await Data(collecting: body, upTo: .max)
        }

        let (data, urlResponse) = try await session.data(for: urlRequest)
        guard let httpResponse = urlResponse as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        var response = HTTPResponse(status: .init(code: httpResponse.statusCode))
        for case let (name as String, value as String) in httpResponse.allHeaderFields {
            guard let fieldName = HTTPField.Name(name) else { continue }
            response.headerFields[fieldName] = value
        }
        return (response, HTTPBody(data))
    }
}
