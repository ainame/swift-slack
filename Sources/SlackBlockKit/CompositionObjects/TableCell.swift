import OpenAPIRuntime

public enum TableCell: Codable, Hashable, Sendable {
    case action(ActionCellObject)
    case richText(RichTextBlock)
    case rawText(RawTextObject)
    case rawNumber(RawNumberObject)
    case unknown(type: String, payload: OpenAPIObjectContainer)

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let type = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .type)

        switch type {
        case "action_cell":
            self = try .action(container.decode(ActionCellObject.self))
        case "rich_text":
            self = try .richText(container.decode(RichTextBlock.self))
        case "raw_text":
            self = try .rawText(container.decode(RawTextObject.self))
        case "raw_number":
            self = try .rawNumber(container.decode(RawNumberObject.self))
        default:
            self = try .unknown(type: type, payload: OpenAPIObjectContainer(from: decoder))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .action(cell):
            try container.encode(cell)
        case let .richText(cell):
            try container.encode(cell)
        case let .rawText(cell):
            try container.encode(cell)
        case let .rawNumber(cell):
            try container.encode(cell)
        case let .unknown(type, payload):
            try container.encode(OpenAPIObjectContainer.unknown(type: type, payload: payload))
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type
    }
}
