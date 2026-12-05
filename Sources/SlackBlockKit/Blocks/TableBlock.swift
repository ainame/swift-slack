public struct TableBlock: Codable, Hashable, Sendable {
    public let type: String
    public let rows: [[TableCell]]
    public let columnSettings: [TableColumnSetting?]?
    public let blockId: String?

    public init(rows: [[TableCell]], columnSettings: [TableColumnSetting?]? = nil, blockId: String? = nil) {
        type = "table"
        self.rows = rows
        self.columnSettings = columnSettings
        self.blockId = blockId
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case rows
        case columnSettings = "column_settings"
        case blockId = "block_id"
    }
}
