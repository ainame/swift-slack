import SlackBlockKit

extension TableBlock: BlockComponent {
    public func render() -> Block {
        .table(self)
    }
}

extension DataTableBlock: BlockComponent {
    public func render() -> Block {
        .dataTable(self)
    }
}
