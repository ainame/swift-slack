import Foundation
import SlackBlockKit
import Testing

struct TableBlockTests {
    @Test func `table with nullable column settings`() throws {
        let json = Data("""
        {
          "type": "table",
          "column_settings": [null, {"align": "right", "is_wrapped": true}],
          "rows": [[{"type": "raw_text", "text": "Revenue"}, {"type": "raw_number", "value": 1.25}]]
        }
        """.utf8)
        let block = try JSONDecoder().decode(Block.self, from: json)
        #expect(block == .table(TableBlock(
            rows: [[.rawText(RawTextObject(text: "Revenue")), .rawNumber(RawNumberObject(value: 1.25))]],
            columnSettings: [nil, TableColumnSetting(align: "right", isWrapped: true)],
        )))
        let encoded = try JSONEncoder().encode(block)
        #expect(try JSONDecoder().decode(Block.self, from: encoded) == block)
    }

    @Test func `data table with action and unknown cells`() throws {
        let json = Data("""
        {
          "type": "data_table",
          "caption": "Tasks",
          "page_size": 10,
          "row_header_column_index": 1,
          "rows": [
            [{"type": "raw_text", "text": "State"}, {"type": "raw_text", "text": "Task"}],
            [{"type": "action_cell",
              "element": {"type": "button", "text": {"type": "plain_text", "text": "Close"}, "value": "T1"},
              "fallback": {"type": "raw_text", "text": "Open"}},
             {"type": "future_cell", "value": "Task A"}]
          ]
        }
        """.utf8)
        let block = try JSONDecoder().decode(Block.self, from: json)
        guard case let .dataTable(table) = block,
              case let .action(cell) = table.rows[1][0],
              case let .unknown(type, _) = table.rows[1][1] else {
            Issue.record("Expected an action and an unknown cell in a data table")
            return
        }
        #expect(table.caption == "Tasks")
        #expect(table.pageSize == 10)
        #expect(table.rowHeaderColumnIndex == 1)
        #expect(cell.element.value == "T1")
        #expect(cell.fallback == .rawText(RawTextObject(text: "Open")))
        #expect(type == "future_cell")
        let encoded = try JSONEncoder().encode(block)
        #expect(try JSONDecoder().decode(Block.self, from: encoded) == block)
    }
}
