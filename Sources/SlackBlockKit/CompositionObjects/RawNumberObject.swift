public struct RawNumberObject: Codable, Hashable, Sendable {
    public let type: String
    public let value: Double
    public let text: String?

    public init(value: Double, text: String? = nil) {
        type = "raw_number"
        self.value = value
        self.text = text
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case value
        case text
    }
}
