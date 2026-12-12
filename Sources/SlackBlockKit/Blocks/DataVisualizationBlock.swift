public struct DataVisualizationBlock: Codable, Hashable, Sendable {
    public let type: String
    public let title: String?
    public let chart: DataVisualizationChart?
    public let blockId: String?

    public init(
        title: String? = nil,
        chart: DataVisualizationChart? = nil,
        blockId: String? = nil,
    ) {
        type = "data_visualization"
        self.title = title
        self.chart = chart
        self.blockId = blockId
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case title
        case chart
        case blockId = "block_id"
    }
}

public struct DataVisualizationChart: Codable, Hashable, Sendable {
    public let type: String?
    public let segments: [DataVisualizationSegment]?
    public let series: [DataVisualizationSeries]?
    public let axisConfig: DataVisualizationAxisConfig?

    public init(
        type: String? = nil,
        segments: [DataVisualizationSegment]? = nil,
        series: [DataVisualizationSeries]? = nil,
        axisConfig: DataVisualizationAxisConfig? = nil,
    ) {
        self.type = type
        self.segments = segments
        self.series = series
        self.axisConfig = axisConfig
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case segments
        case series
        case axisConfig = "axis_config"
    }
}

public struct DataVisualizationSegment: Codable, Hashable, Sendable {
    public let label: String?
    public let value: Double?

    public init(
        label: String? = nil,
        value: Double? = nil,
    ) {
        self.label = label
        self.value = value
    }

    private enum CodingKeys: String, CodingKey {
        case label
        case value
    }
}

public struct DataVisualizationSeries: Codable, Hashable, Sendable {
    public let name: String?
    public let data: [DataVisualizationDataPoint]?

    public init(
        name: String? = nil,
        data: [DataVisualizationDataPoint]? = nil,
    ) {
        self.name = name
        self.data = data
    }

    private enum CodingKeys: String, CodingKey {
        case name
        case data
    }
}

public struct DataVisualizationDataPoint: Codable, Hashable, Sendable {
    public let label: String?
    public let value: Double?

    public init(
        label: String? = nil,
        value: Double? = nil,
    ) {
        self.label = label
        self.value = value
    }

    private enum CodingKeys: String, CodingKey {
        case label
        case value
    }
}

public struct DataVisualizationAxisConfig: Codable, Hashable, Sendable {
    public let categories: [String]?
    public let xLabel: String?
    public let yLabel: String?

    public init(
        categories: [String]? = nil,
        xLabel: String? = nil,
        yLabel: String? = nil,
    ) {
        self.categories = categories
        self.xLabel = xLabel
        self.yLabel = yLabel
    }

    private enum CodingKeys: String, CodingKey {
        case categories
        case xLabel = "x_label"
        case yLabel = "y_label"
    }
}
