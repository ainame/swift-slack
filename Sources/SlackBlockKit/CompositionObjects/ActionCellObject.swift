public struct ActionCellObject: Codable, Hashable, Sendable {
    public let type: String
    public let element: ButtonElement
    public let fallback: ActionCellFallback?

    public init(element: ButtonElement, fallback: ActionCellFallback? = nil) {
        type = "action_cell"
        self.element = element
        self.fallback = fallback
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case element
        case fallback
    }
}
