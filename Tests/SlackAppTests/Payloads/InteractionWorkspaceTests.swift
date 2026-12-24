import Foundation
@testable import SlackApp
import Testing

struct InteractionWorkspaceTests {
    @Test(arguments: [#""team":{"id":"T1","domain":"example"},"#, #""team":null,"#, ""])
    func `shortcuts and suggestions decode with or without a workspace`(team: String) throws {
        let expected = team.contains("T1") ? "T1" : nil
        func decode(_ fields: String) throws -> InteractivePayload {
            let json = """
            {\(team)"user":{"id":"U1"},\(fields)}
            """
            return try JSONDecoder().decode(InteractiveEnvelope.self, from: Data(json.utf8)).body
        }

        guard case let .shortcut(global) = try decode(#""type":"shortcut","trigger_id":"trigger""#),
              case let .messageAction(message) = try decode("""
              "type":"message_action","trigger_id":"trigger","channel":{"id":"C1"},
              "message":{"text":"hello"},"response_url":"https://example.com/response"
              """),
              case let .blockSuggestion(suggestion) = try decode("""
              "type":"block_suggestion","action_id":"search","value":"query",
              "container":{"type":"message","message_ts":"123.456","channel_id":"C1","is_ephemeral":false}
              """) else {
            Issue.record("Unexpected interaction type")
            return
        }
        #expect(global.team?.id == expected)
        #expect(message.team?.id == expected)
        #expect(suggestion.team?.id == expected)
    }
}
