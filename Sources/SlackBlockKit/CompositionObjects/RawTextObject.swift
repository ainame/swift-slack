public struct RawTextObject: Codable, Hashable, Sendable {
    public let type: String
    public let text: String

    public init(text: String) {
        type = "raw_text"
        self.text = text
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case text
    }
}
