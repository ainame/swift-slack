public struct TableColumnSetting: Codable, Hashable, Sendable {
    public let align: String?
    public let isWrapped: Bool?

    public init(align: String? = nil, isWrapped: Bool? = nil) {
        self.align = align
        self.isWrapped = isWrapped
    }

    private enum CodingKeys: String, CodingKey {
        case align
        case isWrapped = "is_wrapped"
    }
}
