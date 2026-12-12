import SlackBlockKit

extension LayoutGridBlock: BlockComponent {
    public func render() -> Block {
        .layout(self)
    }
}

extension DataVisualizationBlock: BlockComponent {
    public func render() -> Block {
        .dataVisualization(self)
    }
}
