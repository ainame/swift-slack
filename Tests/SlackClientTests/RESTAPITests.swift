import Foundation
import HTTPTypes
import OpenAPIRuntime
@testable import SlackClient
import Testing

/// Records requests with the URL they go to, and answers each with the same response.
private actor RecordingTransport: ClientTransport {
    struct Sent {
        var request: HTTPRequest
        var body: Data?
        var baseURL: URL

        var url: String {
            baseURL.absoluteString + (request.path ?? "")
        }
    }

    private(set) var sent: [Sent] = []
    private let status: HTTPResponse.Status
    private let response: String?

    init(status: HTTPResponse.Status = .ok, response: String?) {
        self.status = status
        self.response = response
    }

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID _: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var data: Data?
        if let body {
            data = try await Data(collecting: body, upTo: .max)
        }
        sent.append(Sent(request: request, body: data, baseURL: baseURL))
        return (HTTPResponse(status: status, headerFields: [.contentType: "application/json"]), response.map { HTTPBody($0) })
    }
}

struct RESTAPITests {
    #if AuditLogsAPI
    @Test func `audit logs are filtered and paged, and unknown values decode`() async throws {
        let transport = RecordingTransport(response: """
        {"entries":[{"id":"1","action":"brand_new_action","details":{
            "new_value":{"nested":{"deeper":1}},"previous_value":["a"],"succeeded_users":"[\\"U1\\"]",
            "bot_scopes":"chat:write,users:read","action":"update","unknown_key":1}}],
         "response_metadata":{"next_cursor":"next"}}
        """)
        let output = try await AuditLogsClient(token: "xoxp-test", transport: transport).getLogs(
            query: .init(limit: 10, action: ["user_login", "file_uploaded"], cursor: "abc"),
        )

        let page = try output.ok.body.json
        #expect(page.responseMetadata?.nextCursor == "next")
        let entry = try #require(page.entries?.first)
        #expect(entry.action == "brand_new_action")
        #expect(entry.details?.newValue?.otherValue != nil)
        #expect(entry.details?.previousValue?.stringValues == ["a"])
        #expect(entry.details?.succeededUsers?.encodedUsers == #"["U1"]"#)
        #expect(entry.details?.botScopes?.commaSeparatedScopes == "chat:write,users:read")
        #expect(entry.details?.action?.stringValue == "update")
        let sent = try #require(await transport.sent.first)
        #expect(sent.url == "https://api.slack.com/audit/v1/logs?limit=10&action=user_login,file_uploaded&cursor=abc")
        #expect(sent.request.headerFields[.authorization] == "Bearer xoxp-test")
    }

    @Test func `an audit logs error without a body keeps its status`() async throws {
        let transport = RecordingTransport(status: .unauthorized, response: nil)
        let output = try await AuditLogsClient(token: "xoxp-test", transport: transport).getLogs()

        guard case let .undocumented(statusCode, _) = output else {
            Issue.record("Unexpected output \(output)")
            return
        }
        #expect(statusCode == 401)
    }
    #endif

    #if SCIMAPI
    @Test func `SCIM users are created from a JSON body`() async throws {
        let transport = RecordingTransport(status: .created, response: #"{"id":"U1","userName":"alice"}"#)
        let output = try await SCIMClient(token: "xoxp-test", transport: transport).usersCreate(body: .json(.init(
            schemas: ["urn:ietf:params:scim:schemas:core:2.0:User"],
            userName: "alice",
            emails: [.init(value: "alice@example.com", primary: true)],
            enterpriseUser: .init(department: "Sales"),
        )))

        #expect(try output.created.body.json.id == "U1")
        let sent = try #require(await transport.sent.first)
        #expect(sent.request.method == .post)
        #expect(sent.url == "https://api.slack.com/scim/v2/Users")
        #expect(sent.request.headerFields[.authorization] == "Bearer xoxp-test")
        #expect(sent.request.headerFields[.contentType]?.hasPrefix("application/json") == true)
        let data = try #require(sent.body)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["userName"] as? String == "alice")
        let extensionKey = "urn:ietf:params:scim:schemas:extension:enterprise:2.0:User"
        #expect((body[extensionKey] as? [String: String]) == ["department": "Sales"])
    }

    @Test func `the server URL can be replaced, such as for GovSlack`() async throws {
        let transport = RecordingTransport(response: "{}")
        let serverURL = try #require(URL(string: "https://api.slack-gov.com/scim/v2"))
        _ = try await SCIMClient(serverURL: serverURL, token: "xoxp-test", transport: transport)
            .usersList(query: .init(startIndex: 11, count: 10))

        #expect(await transport.sent.first?.url == "https://api.slack-gov.com/scim/v2/Users?startIndex=11&count=10")
    }

    @Test func `SCIM patches, replaces and deletes a resource by ID`() async throws {
        let transport = RecordingTransport(response: "{}")
        let client = SCIMClient(token: "xoxp-test", transport: transport)
        _ = try await client.usersPatch(path: .init(id: "U1"), body: .json(.init(
            schemas: ["urn:ietf:params:scim:api:messages:2.0:PatchOp"],
            operations: [.init(op: .replace, path: "active", value: false)],
        )))
        _ = try await client.groupsUpdate(path: .init(id: "S1"), body: .json(.init(displayName: "Team")))
        _ = try await client.groupsDelete(path: .init(id: "S1"))

        let sent = await transport.sent
        #expect(sent.map(\.request.method) == [.patch, .put, .delete])
        #expect(sent.map(\.url) == [
            "https://api.slack.com/scim/v2/Users/U1",
            "https://api.slack.com/scim/v2/Groups/S1",
            "https://api.slack.com/scim/v2/Groups/S1",
        ])
        let data = try #require(sent[0].body)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let operation = try #require((body["Operations"] as? [[String: Any]])?.first)
        #expect(operation["op"] as? String == "replace")
        #expect(operation["value"] as? Bool == false)
    }

    @Test(arguments: [
        #"{"Errors":{"description":"user_not_found","code":404}}"#,
        #"{"schemas":["urn:ietf:params:scim:api:messages:2.0:Error"],"detail":"user_not_found","status":404}"#,
    ])
    func `SCIM errors carry their status and description`(response: String) async throws {
        let transport = RecordingTransport(status: .notFound, response: response)
        let output = try await SCIMClient(token: "xoxp-test", transport: transport).usersGet(path: .init(id: "U0"))

        guard case let .default(statusCode, failure) = output else {
            Issue.record("Unexpected output \(output)")
            return
        }
        #expect(statusCode == 404)
        let error = try failure.body.json
        #expect(error.errors?.description == "user_not_found" || error.detail == "user_not_found")
    }
    #endif
}
