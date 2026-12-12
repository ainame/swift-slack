import Foundation
import OpenAPIRuntime

/// Enum for all possible block types that can be used in views
public enum Block: Codable, Hashable, Sendable {
    case actions(ActionsBlock)
    case alert(AlertBlock)
    case authProvider(AuthProviderBlock)
    case card(CardBlock)
    case carousel(CarouselBlock)
    case container(ContainerBlock)
    case context(ContextBlock)
    case contextActions(ContextActionsBlock)
    case dataTable(DataTableBlock)
    case divider(DividerBlock)
    case file(FileBlock)
    case header(HeaderBlock)
    case image(ImageBlock)
    case input(InputBlock)
    case markdown(MarkdownBlock)
    case plan(PlanBlock)
    case richText(RichTextBlock)
    case section(SectionBlock)
    case table(TableBlock)
    case taskCard(TaskCardBlock)
    case video(VideoBlock)
    case layout(LayoutGridBlock)
    case dataVisualization(DataVisualizationBlock)
    case unknown(type: String, payload: OpenAPIObjectContainer)

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let typeContainer = try decoder.container(keyedBy: CodingKeys.self)
        let type = try typeContainer.decode(String.self, forKey: .type)

        switch type {
        case "actions":
            self = try .actions(container.decode(ActionsBlock.self))
        case "alert":
            self = try .alert(container.decode(AlertBlock.self))
        case "auth_provider":
            self = try .authProvider(container.decode(AuthProviderBlock.self))
        case "card":
            self = try .card(container.decode(CardBlock.self))
        case "carousel":
            self = try .carousel(container.decode(CarouselBlock.self))
        case "container":
            self = try .container(container.decode(ContainerBlock.self))
        case "context":
            self = try .context(container.decode(ContextBlock.self))
        case "context_actions":
            self = try .contextActions(container.decode(ContextActionsBlock.self))
        case "data_table":
            self = try .dataTable(container.decode(DataTableBlock.self))
        case "divider":
            self = try .divider(container.decode(DividerBlock.self))
        case "file":
            self = try .file(container.decode(FileBlock.self))
        case "header":
            self = try .header(container.decode(HeaderBlock.self))
        case "image":
            self = try .image(container.decode(ImageBlock.self))
        case "input":
            self = try .input(container.decode(InputBlock.self))
        case "markdown":
            self = try .markdown(container.decode(MarkdownBlock.self))
        case "plan":
            self = try .plan(container.decode(PlanBlock.self))
        case "rich_text":
            self = try .richText(container.decode(RichTextBlock.self))
        case "section":
            self = try .section(container.decode(SectionBlock.self))
        case "table":
            self = try .table(container.decode(TableBlock.self))
        case "task_card":
            self = try .taskCard(container.decode(TaskCardBlock.self))
        case "video":
            self = try .video(container.decode(VideoBlock.self))
        case "layout":
            self = try .layout(container.decode(LayoutGridBlock.self))
        case "data_visualization":
            self = try .dataVisualization(container.decode(DataVisualizationBlock.self))
        default:
            self = try .unknown(type: type, payload: OpenAPIObjectContainer(from: decoder))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()

        switch self {
        case let .actions(block):
            try container.encode(block)
        case let .alert(block):
            try container.encode(block)
        case let .authProvider(block):
            try container.encode(block)
        case let .card(block):
            try container.encode(block)
        case let .carousel(block):
            try container.encode(block)
        case let .container(block):
            try container.encode(block)
        case let .context(block):
            try container.encode(block)
        case let .contextActions(block):
            try container.encode(block)
        case let .dataTable(block):
            try container.encode(block)
        case let .divider(block):
            try container.encode(block)
        case let .file(block):
            try container.encode(block)
        case let .header(block):
            try container.encode(block)
        case let .image(block):
            try container.encode(block)
        case let .input(block):
            try container.encode(block)
        case let .markdown(block):
            try container.encode(block)
        case let .plan(block):
            try container.encode(block)
        case let .richText(block):
            try container.encode(block)
        case let .section(block):
            try container.encode(block)
        case let .table(block):
            try container.encode(block)
        case let .taskCard(block):
            try container.encode(block)
        case let .video(block):
            try container.encode(block)
        case let .layout(value):
            try container.encode(value)
        case let .dataVisualization(value):
            try container.encode(value)
        case let .unknown(type, payload):
            try container.encode(OpenAPIObjectContainer.unknown(type: type, payload: payload))
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type
    }
}
