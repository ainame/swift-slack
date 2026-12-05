public struct DataTableBlock: Codable, Hashable, Sendable {
    public let type: String
    public let rows: [[TableCell]]
    public let caption: String?
    public let pageSize: Int?
    public let rowHeaderColumnIndex: Int?
    public let blockId: String?

    public init(rows: [[TableCell]], caption: String? = nil, pageSize: Int? = nil, rowHeaderColumnIndex: Int? = nil, blockId: String? = nil) {
        type = "data_table"
        self.rows = rows
        self.caption = caption
        self.pageSize = pageSize
        self.rowHeaderColumnIndex = rowHeaderColumnIndex
        self.blockId = blockId
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case rows
        case caption
        case pageSize = "page_size"
        case rowHeaderColumnIndex = "row_header_column_index"
        case blockId = "block_id"
    }
}
