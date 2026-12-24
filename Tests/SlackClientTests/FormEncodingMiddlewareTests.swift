import Foundation
import HTTPTypes
import OpenAPIRuntime
@testable import SlackBlockKit
@testable import SlackClient
import Testing

struct FormEncodingMiddlewareTests {
    @Test
    func `preserves typed block kit payloads in form encoding`() async throws {
        let blockValue = #"{"command":"git diff --stat main..HEAD && printf '\n---\n' && echo a&b=c","approved":true}"#
        let payload = Operations.ChatPostMessage.Input.Body.JsonPayload(
            blocks: [
                .section(SectionBlock(
                    text: .init(type: .mrkdwn, text: "*Approval required*\nReview diff", verbatim: true),
                )),
                .actions(ActionsBlock(
                    elements: [
                        .button(ButtonElement(
                            text: .init(type: .plainText, text: "Approve"),
                            actionId: "approval_approve",
                            value: blockValue,
                        )),
                    ],
                    blockId: "approval_actions",
                )),
            ],
            channel: "C123",
            replyBroadcast: true,
            text: "Approval required",
        )

        let jsonData = try JSONEncoder().encode(payload)
        var request = HTTPRequest(
            method: .post,
            scheme: "https",
            authority: "slack.com",
            path: "/api/chat.postMessage",
        )
        request.headerFields[HTTPField.Name.contentType] = "application/json; charset=utf-8"

        let middleware = FormEncodingMiddleware()
        let intercepted = try await middleware.intercept(
            request,
            body: HTTPBody(jsonData),
            baseURL: #require(URL(string: "https://slack.com/api")),
            operationID: "chatPostMessage",
            next: { request, body, _ in
                (HTTPResponse(status: .ok, headerFields: request.headerFields), body)
            },
        )

        #expect(intercepted.0.headerFields[HTTPField.Name.contentType] == "application/x-www-form-urlencoded")
        let body = try #require(intercepted.1)
        let formString = try await String(decoding: Data(collecting: body, upTo: .max), as: UTF8.self)
        let fields = try #require(parseFormBody(formString))

        #expect(fields["channel"] == "C123")
        #expect(fields["text"] == "Approval required")
        #expect(fields["reply_broadcast"] == "true")

        let blocksValue = try #require(fields["blocks"])
        let blocksData = try #require(blocksValue.data(using: String.Encoding.utf8))
        let blocks = try JSONDecoder().decode([Block].self, from: blocksData)

        guard case let .actions(actionsBlock)? = blocks.last,
              case let .button(buttonElement)? = actionsBlock.elements.first else {
            Issue.record("Expected final block to be an actions block with a button")
            return
        }

        #expect(buttonElement.value == blockValue)
    }

    @Test
    func `preserves a numeric Slackbot skills limit of one`() async throws {
        let payload = Operations.SlackbotSkillsList.Input.Body.JsonPayload(limit: 1)
        var request = HTTPRequest(
            method: .post,
            scheme: "https",
            authority: "slack.com",
            path: "/api/slackbot.skills.list",
        )
        request.headerFields[.contentType] = "application/json"
        let (_, body) = try await FormEncodingMiddleware().intercept(
            request,
            body: HTTPBody(JSONEncoder().encode(payload)),
            baseURL: #require(URL(string: "https://slack.com/api")),
            operationID: "slackbotSkillsList",
            next: { _, body, _ in (HTTPResponse(status: .ok), body) },
        )
        let data = try await Data(collecting: #require(body), upTo: .max)
        #expect(String(decoding: data, as: UTF8.self) == "limit=1")
    }

    @Test
    func `encodes the first page of a paged method as numbers`() async throws {
        let payload = Operations.FilesList.Input.Body.JsonPayload(channel: "C1", count: 100, page: 1)
        var request = HTTPRequest(
            method: .post,
            scheme: "https",
            authority: "slack.com",
            path: "/api/files.list",
        )
        request.headerFields[.contentType] = "application/json"
        let (_, body) = try await FormEncodingMiddleware().intercept(
            request,
            body: HTTPBody(JSONEncoder().encode(payload)),
            baseURL: #require(URL(string: "https://slack.com/api")),
            operationID: Operations.FilesList.id,
            next: { _, body, _ in (HTTPResponse(status: .ok), body) },
        )
        let data = try await Data(collecting: #require(body), upTo: .max)
        let fields = try #require(parseFormBody(String(decoding: data, as: UTF8.self)))
        #expect(fields == ["channel": "C1", "count": "100", "page": "1"])
    }

    @Test
    func `encodes admin Slackbot skill ID lists as comma-separated form values`() async throws {
        let payload = Operations.AdminSlackbotSkillsPublish.Input.Body.JsonPayload(skillIds: ["SK1", "SK2"])
        var request = HTTPRequest(
            method: .post,
            scheme: "https",
            authority: "slack.com",
            path: "/api/admin.slackbot.skills.publish",
        )
        request.headerFields[.contentType] = "application/json"
        let (_, body) = try await FormEncodingMiddleware().intercept(
            request,
            body: HTTPBody(JSONEncoder().encode(payload)),
            baseURL: #require(URL(string: "https://slack.com/api")),
            operationID: Operations.AdminSlackbotSkillsPublish.id,
            next: { _, body, _ in (HTTPResponse(status: .ok), body) },
        )
        let data = try await Data(collecting: #require(body), upTo: .max)
        let fields = try #require(parseFormBody(String(decoding: data, as: UTF8.self)))
        #expect(fields == ["skill_ids": "SK1,SK2"])
    }

    @Test(arguments: [Operations.SlackbotSkillSetsItemsAdd.id, Operations.SlackbotSkillSetsItemsRemove.id])
    func `skill set item IDs use comma separated form values`(operationID: String) async throws {
        let payload = Operations.SlackbotSkillSetsItemsAdd.Input.Body.JsonPayload(
            skillSetId: "SS1",
            skillIds: ["SK1", "SK2"],
        )
        var request = HTTPRequest(method: .post, scheme: "https", authority: "slack.com", path: "/api")
        request.headerFields[.contentType] = "application/json"
        let (_, body) = try await FormEncodingMiddleware().intercept(
            request,
            body: HTTPBody(JSONEncoder().encode(payload)),
            baseURL: #require(URL(string: "https://slack.com/api")),
            operationID: operationID,
            next: { _, body, _ in (HTTPResponse(status: .ok), body) },
        )
        let data = try await Data(collecting: #require(body), upTo: .max)
        let fields = try #require(parseFormBody(String(decoding: data, as: UTF8.self)))
        #expect(fields == ["skill_set_id": "SS1", "skill_ids": "SK1,SK2"])
    }

    @Test func `assistant search filter lists use comma separated values`() async throws {
        var request = HTTPRequest(method: .post, scheme: "https", authority: "slack.com", path: "/api/assistant.search.context")
        request.headerFields[.contentType] = "application/json"
        let (_, body) = try await FormEncodingMiddleware().intercept(
            request,
            body: HTTPBody(Data(#"{"channel_types":["im","mpim"],"content_types":["messages","files"]}"#.utf8)),
            baseURL: #require(URL(string: "https://slack.com/api")),
            operationID: "assistantSearchContext",
            next: { _, body, _ in (HTTPResponse(status: .ok), body) },
        )
        let data = try await Data(collecting: #require(body), upTo: .max)
        let fields = try #require(parseFormBody(String(decoding: data, as: UTF8.self)))
        #expect(fields == ["channel_types": "im,mpim", "content_types": "messages,files"])
    }

    @Test func `managed install scope and workspace lists use comma separated values`() async throws {
        var request = HTTPRequest(method: .post, scheme: "https", authority: "slack.com", path: "/api/apps.managedInstall")
        request.headerFields[.contentType] = "application/json"
        let (_, body) = try await FormEncodingMiddleware().intercept(
            request,
            body: HTTPBody(Data(#"{"app_id":"A1","team_ids":["T1","T2"],"bot_scopes":["chat:write","files:read"]}"#.utf8)),
            baseURL: #require(URL(string: "https://slack.com/api")),
            operationID: "appsManagedInstall",
            next: { _, body, _ in (HTTPResponse(status: .ok), body) },
        )
        let data = try await Data(collecting: #require(body), upTo: .max)
        let fields = try #require(parseFormBody(String(decoding: data, as: UTF8.self)))
        #expect(fields == ["app_id": "A1", "team_ids": "T1,T2", "bot_scopes": "chat:write,files:read"])
    }

    /// The form is shorter than the JSON body for ASCII text, and longer once text is percent-encoded.
    @Test(arguments: ["hello", "こんにちは世界、デプロイが完了しました"])
    func `content length matches the form body`(text: String) async throws {
        let transport = RecordingTransport()
        let client = await Slack(transport: transport, configuration: .init(token: "xoxb-test")).client

        _ = try await client.chatPostMessage(body: .json(.init(channel: "C1", text: text)))

        let sent = try #require(await transport.requests.first)
        #expect(sent.request.headerFields[.contentLength] == String(sent.body.count))
        #expect(parseFormBody(String(decoding: sent.body, as: UTF8.self)) == ["channel": "C1", "text": text])
    }

    @Test func `leaves a request that is not JSON unchanged`() async throws {
        var request = HTTPRequest(method: .post, scheme: "https", authority: "slack.com", path: "/api")
        request.headerFields = [.contentType: "text/plain", .contentLength: "5"]
        let sent = try await intercept(request, body: "hello", operationID: "test")
        #expect(sent.request == request)
        #expect(sent.body == "hello")
    }

    @Test(arguments: [
        (Operations.AdminAppsConfigLookup.id, "app_ids"),
        (Operations.AdminConversationsInvite.id, "user_ids"),
        (Operations.AdminConversationsSearch.id, "search_channel_types"),
        (Operations.AdminConversationsSearch.id, "team_ids"),
        (Operations.AdminConversationsSetTeams.id, "target_team_ids"),
        (Operations.AdminFunctionsList.id, "app_ids"),
        (Operations.AdminUsergroupsAddChannels.id, "channel_ids"),
        (Operations.AdminUsergroupsAddTeams.id, "team_ids"),
        (Operations.AdminUsergroupsRemoveChannels.id, "channel_ids"),
        (Operations.MigrationExchange.id, "users"),
        (Operations.UsergroupsCreate.id, "channels"),
        (Operations.UsergroupsUpdate.id, "channels"),
        (Operations.UsergroupsUsersUpdate.id, "users"),
    ])
    func `lists that Slack documents as comma separated are joined`(operationID: String, field: String) async throws {
        #expect(try await formFields(#"{"\#(field)":["A1","B2"]}"#, operationID: operationID) == [field: "A1,B2"])
    }

    @Test func `an empty user group member list stays a JSON array`() async throws {
        let fields = try await formFields(#"{"usergroup":"S1","users":[]}"#, operationID: Operations.UsergroupsUsersUpdate.id)
        #expect(fields == ["usergroup": "S1", "users": "[]"])
    }

    @Test(arguments: [
        (Operations.AssistantSearchContext.id, "term_clauses", #"["a","b"]"#),
        (Operations.AssistantThreadsSetStatus.id, "loading_messages", #"["Reading, then writing","Done"]"#),
        (Operations.ChatStartStream.id, "chunks", #"[{"text":"hi"}]"#),
        (Operations.ChatUpdate.id, "file_ids", #"["F1","F2"]"#),
    ])
    func `other lists stay JSON arrays`(operationID: String, field: String, value: String) async throws {
        #expect(try await formFields(#"{"\#(field)":\#(value)}"#, operationID: operationID) == [field: value])
    }

    private func formFields(_ json: String, operationID: String) async throws -> [String: String]? {
        var request = HTTPRequest(method: .post, scheme: "https", authority: "slack.com", path: "/api")
        request.headerFields[.contentType] = "application/json"
        return try await parseFormBody(intercept(request, body: json, operationID: operationID).body)
    }

    private func intercept(
        _ request: HTTPRequest,
        body: String,
        operationID: String,
    ) async throws -> (request: HTTPRequest, body: String) {
        let transport = RecordingTransport()
        _ = try await FormEncodingMiddleware().intercept(
            request,
            body: HTTPBody(body),
            baseURL: #require(URL(string: "https://slack.com/api")),
            operationID: operationID,
        ) { try await transport.send($0, body: $1, baseURL: $2, operationID: operationID) }
        let sent = try #require(await transport.requests.first)
        return (sent.request, String(decoding: sent.body, as: UTF8.self))
    }

    private func parseFormBody(_ body: String) -> [String: String]? {
        var fields: [String: String] = [:]

        for pair in body.split(separator: "&") {
            guard let separatorIndex = pair.firstIndex(of: "=") else {
                return nil
            }
            let key = String(pair[..<separatorIndex]).removingPercentEncoding
            let value = String(pair[pair.index(after: separatorIndex)...]).removingPercentEncoding
            guard let key, let value else {
                return nil
            }
            fields[key] = value
        }

        return fields
    }
}

private actor RecordingTransport: ClientTransport {
    private(set) var requests: [(request: HTTPRequest, body: Data)] = []

    func send(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL _: URL,
        operationID _: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        try await requests.append((request, Data(collecting: body ?? HTTPBody(), upTo: .max)))
        return (HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]), HTTPBody(#"{"ok":true}"#))
    }
}
