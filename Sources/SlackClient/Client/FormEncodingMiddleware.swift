import CoreFoundation
import Foundation
import HTTPTypes
import OpenAPIRuntime

struct FormEncodingMiddleware: ClientMiddleware {
    private static let formURLEncodedAllowedCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~",
    )

    // These lists use comma-separated form values in java-slack-sdk. Other lists that it joins stay JSON arrays,
    // which Slack's Node SDK sends, unless Slack documents the comma-separated form. Never join free text, such as
    // the `loading_messages` of `assistant.threads.setStatus`: the text can contain commas.
    private static let commaSeparatedFields: [String: Set<String>] = [
        "adminAnalyticsChannelsActivity": ["channel_ids"],
        "adminAnalyticsMembersActivity": ["member_types", "user_ids"],
        "adminAnalyticsMembersMetadata": ["member_types"],
        "adminAppsConfigLookup": ["app_ids", "rich_link_preview_types"],
        "adminAppsMcpServersPermissionsSet": ["user_ids", "usergroup_ids"],
        "adminAppsPermissionsAdd": ["user_ids", "usergroup_ids", "channel_ids"],
        "adminAppsPermissionsRemove": ["user_ids", "usergroup_ids", "channel_ids"],
        "adminAppsPermissionsSet": ["user_ids", "usergroup_ids", "channel_ids"],
        "adminConversationsBulkSetExcludeFromSlackAi": ["channel_ids"],
        "adminConversationsBulkSetProperties": ["channel_ids"],
        "adminConversationsInvite": ["user_ids"],
        "adminConversationsKick": ["user_ids"],
        "adminConversationsSearch": ["connected_team_ids", "search_channel_types", "team_ids"],
        "adminConversationsSetTeams": ["target_team_ids"],
        "adminFunctionsList": ["app_ids"],
        "adminSlackbotSkillsList": ["creator_ids"],
        "adminSlackbotSkillsPublish": ["skill_ids"],
        "adminSlackbotSkillsSetAutoEnabled": ["usergroup_ids"],
        "adminSlackbotSkillsUnpublish": ["skill_ids"],
        "adminUsergroupsAddChannels": ["channel_ids"],
        "adminUsergroupsAddTeams": ["team_ids"],
        "adminUsergroupsAddUsers": ["users"],
        "adminUsergroupsRemoveChannels": ["channel_ids"],
        "adminUsergroupsRemoveTeams": ["team_ids"],
        "adminUsergroupsRemoveUsers": ["users"],
        "adminUsersAccessPause": ["user_ids"],
        "adminUsersAccessResume": ["user_ids"],
        "adminWorkflowsSearch": ["collaborator_ids", "step_function_ids"],
        "appsManagedInstall": ["team_ids", "bot_scopes", "user_scopes"],
        "appsManagedPermissionsSet": ["user_ids", "usergroup_ids"],
        "appsManagedTeamAccessRevoke": ["team_ids"],
        "assistantSearchContext": ["channel_types", "content_types"],
        "functionsDistributionsPermissionsAdd": ["user_ids"],
        "functionsDistributionsPermissionsRemove": ["user_ids"],
        "functionsDistributionsPermissionsSet": ["user_ids", "team_ids", "org_ids"],
        "migrationExchange": ["users"],
        "slackbotSkillSetsItemsAdd": ["skill_ids"],
        "slackbotSkillSetsItemsRemove": ["skill_ids"],
        "usergroupsCreate": ["additional_channels", "channels"],
        "usergroupsUpdate": ["additional_channels", "channels"],
        "usergroupsUsersUpdate": ["additional_channels", "users"],
        "workflowsTriggersPermissionsAdd": ["user_ids", "channel_ids", "team_ids", "org_ids"],
        "workflowsTriggersPermissionsRemove": ["user_ids", "channel_ids", "team_ids", "org_ids"],
        "workflowsTriggersPermissionsSet": ["user_ids", "channel_ids", "team_ids", "org_ids"],
    ]

    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?),
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let transformedRequest = try await transformToFormEncoded(request, body: body, operationID: operationID)
        return try await next(transformedRequest.request, transformedRequest.body, baseURL)
    }

    private func transformToFormEncoded(
        _ request: HTTPRequest,
        body: HTTPBody?,
        operationID: String,
    ) async throws -> (request: HTTPRequest, body: HTTPBody?) {
        // Only transform POST requests with application/json content-type
        guard request.method == .post,
              let contentType = request.headerFields[.contentType],
              contentType.contains("application/json"),
              let body else {
            return (request, body)
        }

        // Read the JSON body
        let jsonData = try await Data(collecting: body, upTo: .max)

        // Parse JSON to extract fields
        guard let jsonObject = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            return (request, body)
        }

        // Convert to form-urlencoded
        var commaSeparatedFields = Self.commaSeparatedFields[operationID] ?? []
        if operationID == "usergroupsUsersUpdate", (jsonObject["users"] as? [Any])?.isEmpty == true {
            // java-slack-sdk sends an empty member list as `[]` instead of an empty string.
            commaSeparatedFields.remove("users")
        }
        let formData = try convertJSONToForm(jsonObject, commaSeparatedFields: commaSeparatedFields)
        let formBody = HTTPBody(Data(formData.utf8))

        // Update request headers
        var transformedRequest = request
        transformedRequest.headerFields[.contentType] = "application/x-www-form-urlencoded"
        // The request carries the JSON body's length. URLSession sends this header as is, so a stale value
        // truncates a longer form or leaves Slack waiting for the rest of a shorter one.
        transformedRequest.headerFields[.contentLength] = String(formData.utf8.count)

        return (transformedRequest, formBody)
    }

    private func convertJSONToForm(_ jsonObject: [String: Any], commaSeparatedFields: Set<String>) throws -> String {
        var formComponents: [String] = []

        for (key, value) in jsonObject {
            let formValue: String

            if commaSeparatedFields.contains(key), let ids = value as? [String] {
                formValue = ids.joined(separator: ",")
            } else if isNestedStructure(value) {
                // Convert nested objects/arrays to JSON strings
                let jsonData = try JSONSerialization.data(withJSONObject: value)
                formValue = String(data: jsonData, encoding: .utf8) ?? ""
            } else if let stringValue = value as? String {
                formValue = stringValue
            } else if let numberValue = value as? NSNumber {
                if CFGetTypeID(numberValue) == CFBooleanGetTypeID() {
                    formValue = numberValue.boolValue ? "true" : "false"
                } else {
                    formValue = numberValue.stringValue
                }
            } else {
                // Fallback: convert to JSON string
                let jsonData = try JSONSerialization.data(withJSONObject: value)
                formValue = String(data: jsonData, encoding: .utf8) ?? ""
            }

            // URL encode both key and value
            let encodedKey = key.addingPercentEncoding(withAllowedCharacters: Self.formURLEncodedAllowedCharacters) ?? key
            let encodedValue = formValue.addingPercentEncoding(withAllowedCharacters: Self.formURLEncodedAllowedCharacters) ?? formValue

            formComponents.append("\(encodedKey)=\(encodedValue)")
        }

        return formComponents.joined(separator: "&")
    }

    private func isNestedStructure(_ value: Any) -> Bool {
        value is [String: Any] || value is [Any]
    }
}
