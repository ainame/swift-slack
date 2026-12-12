public struct LayoutGridBlock: Codable, Hashable, Sendable {
    public let type: String
    public let label: String?
    public let rows: [LayoutRow]?
    public let isLabelVisible: Bool?
    public let gridLines: String?
    public let fallback: [Block]?
    public let blockId: String?

    public init(
        label: String? = nil,
        rows: [LayoutRow]? = nil,
        isLabelVisible: Bool? = nil,
        gridLines: String? = nil,
        fallback: [Block]? = nil,
        blockId: String? = nil,
    ) {
        type = "layout"
        self.label = label
        self.rows = rows
        self.isLabelVisible = isLabelVisible
        self.gridLines = gridLines
        self.fallback = fallback
        self.blockId = blockId
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case label
        case rows
        case isLabelVisible = "is_label_visible"
        case gridLines = "grid_lines"
        case fallback
        case blockId = "block_id"
    }
}

public struct LayoutRow: Codable, Hashable, Sendable {
    public let items: [LayoutItem]?

    public init(
        items: [LayoutItem]? = nil,
    ) {
        self.items = items
    }

    private enum CodingKeys: String, CodingKey {
        case items
    }
}

public struct LayoutItem: Codable, Hashable, Sendable {
    public let block: Block?
    public let width: String?
    public let horizontalAlignment: String?

    public init(
        block: Block? = nil,
        width: String? = nil,
        horizontalAlignment: String? = nil,
    ) {
        self.block = block
        self.width = width
        self.horizontalAlignment = horizontalAlignment
    }

    private enum CodingKeys: String, CodingKey {
        case block
        case width
        case horizontalAlignment = "horizontal_alignment"
    }
}
