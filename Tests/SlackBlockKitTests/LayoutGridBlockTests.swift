import Foundation
import SlackBlockKit
import Testing

struct LayoutGridBlockTests {
    @Test func `nested blocks preserve their types and fields`() throws {
        let json = Data("""
        {
          "type": "layout",
          "is_label_visible": false,
          "rows": [{"items": [{
            "horizontal_alignment": "center",
            "block": {
              "type": "data_visualization",
              "chart": {"type": "bar", "series": [{"data": [{"label": "December", "value": 1.25}]}]}
            }
          }]}],
          "fallback": [{"type": "rich_text", "elements": [
            {"type": "rich_text_preformatted", "language": "swift", "elements": [{"type": "text", "text": "let a = 1"}]},
            {"type": "rich_text_section", "elements": [{"type": "workflow_mention", "workflow_id": "W123"}]}
          ]}]
        }
        """.utf8)

        let block = try JSONDecoder().decode(Block.self, from: json)
        guard case let .layout(layout) = block,
              case let .dataVisualization(visualization)? = layout.rows?.first?.items?.first?.block,
              case let .richText(fallback)? = layout.fallback?.first,
              case let .preformatted(preformatted)? = fallback.elements.first,
              case let .section(section)? = fallback.elements.last,
              case let .workflowMention(mention)? = section.elements.first else {
            Issue.record("Expected typed chart and rich text in the layout")
            return
        }
        #expect(layout.isLabelVisible == false)
        #expect(layout.rows?.first?.items?.first?.horizontalAlignment == "center")
        #expect(visualization.chart?.series?.first?.data?.first?.value == 1.25)
        #expect(preformatted.language == "swift")
        #expect(mention.workflowId == "W123")
        #expect(try JSONDecoder().decode(Block.self, from: JSONEncoder().encode(block)) == block)
    }
}
