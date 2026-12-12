public struct RichTextAttachmentMentionElement: Codable, Hashable, Sendable {
    public let type: String
    public let appId: String?
    public let channelId: String?
    public let entityId: String?
    public let fullSizePreviewEnabled: Bool?
    public let iconName: String?
    public let iconUrl: String?
    public let productName: String?
    public let referenceObjectType: String?
    public let style: RichTextLimitedStyle?
    public let text: String?
    public let ts: String?
    public let url: String?

    public init(
        appId: String? = nil,
        channelId: String? = nil,
        entityId: String? = nil,
        fullSizePreviewEnabled: Bool? = nil,
        iconName: String? = nil,
        iconUrl: String? = nil,
        productName: String? = nil,
        referenceObjectType: String? = nil,
        style: RichTextLimitedStyle? = nil,
        text: String? = nil,
        ts: String? = nil,
        url: String? = nil,
    ) {
        type = "attachment_mention"
        self.appId = appId
        self.channelId = channelId
        self.entityId = entityId
        self.fullSizePreviewEnabled = fullSizePreviewEnabled
        self.iconName = iconName
        self.iconUrl = iconUrl
        self.productName = productName
        self.referenceObjectType = referenceObjectType
        self.style = style
        self.text = text
        self.ts = ts
        self.url = url
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case appId = "app_id"
        case channelId = "channel_id"
        case entityId = "entity_id"
        case fullSizePreviewEnabled = "full_size_preview_enabled"
        case iconName = "icon_name"
        case iconUrl = "icon_url"
        case productName = "product_name"
        case referenceObjectType = "reference_object_type"
        case style
        case text
        case ts
        case url
    }
}

public struct RichTextCanvasElement: Codable, Hashable, Sendable {
    public let type: String
    public let fileId: String?
    public let hideTitle: Bool?
    public let isSkillInvocation: Bool?
    public let label: String?
    public let sectionId: String?
    public let style: RichTextLimitedStyle?
    public let text: String?
    public let url: String?

    public init(
        fileId: String? = nil,
        hideTitle: Bool? = nil,
        isSkillInvocation: Bool? = nil,
        label: String? = nil,
        sectionId: String? = nil,
        style: RichTextLimitedStyle? = nil,
        text: String? = nil,
        url: String? = nil,
    ) {
        type = "canvas"
        self.fileId = fileId
        self.hideTitle = hideTitle
        self.isSkillInvocation = isSkillInvocation
        self.label = label
        self.sectionId = sectionId
        self.style = style
        self.text = text
        self.url = url
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case fileId = "file_id"
        case hideTitle = "hide_title"
        case isSkillInvocation = "is_skill_invocation"
        case label
        case sectionId = "section_id"
        case style
        case text
        case url
    }
}

public struct RichTextCanvasMessageUnfurlElement: Codable, Hashable, Sendable {
    public let type: String
    public let rootMessageChannel: String?
    public let rootMessageTs: String?
    public let style: RichTextLimitedStyle?

    public init(
        rootMessageChannel: String? = nil,
        rootMessageTs: String? = nil,
        style: RichTextLimitedStyle? = nil,
    ) {
        type = "canvas_message_unfurl"
        self.rootMessageChannel = rootMessageChannel
        self.rootMessageTs = rootMessageTs
        self.style = style
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case rootMessageChannel = "root_message_channel"
        case rootMessageTs = "root_message_ts"
        case style
    }
}

public struct RichTextCanvasUserMentionElement: Codable, Hashable, Sendable {
    public let type: String
    public let style: RichTextLimitedStyle?
    public let threadId: String?
    public let userId: String?

    public init(
        style: RichTextLimitedStyle? = nil,
        threadId: String? = nil,
        userId: String? = nil,
    ) {
        type = "canvas_user_mention"
        self.style = style
        self.threadId = threadId
        self.userId = userId
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case style
        case threadId = "thread_id"
        case userId = "user_id"
    }
}

public struct RichTextMessageMentionElement: Codable, Hashable, Sendable {
    public let type: String
    public let authorId: String?
    public let channelId: String?
    public let messageTs: String?
    public let style: RichTextLimitedStyle?
    public let text: String?
    public let threadTs: String?
    public let url: String?

    public init(
        authorId: String? = nil,
        channelId: String? = nil,
        messageTs: String? = nil,
        style: RichTextLimitedStyle? = nil,
        text: String? = nil,
        threadTs: String? = nil,
        url: String? = nil,
    ) {
        type = "message_mention"
        self.authorId = authorId
        self.channelId = channelId
        self.messageTs = messageTs
        self.style = style
        self.text = text
        self.threadTs = threadTs
        self.url = url
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case authorId = "author_id"
        case channelId = "channel_id"
        case messageTs = "message_ts"
        case style
        case text
        case threadTs = "thread_ts"
        case url
    }
}

public struct RichTextWorkObjectMentionElement: Codable, Hashable, Sendable {
    public let type: String
    public let appId: String?
    public let entityId: String?
    public let fullSizePreviewEnabled: Bool?
    public let iconUrl: String?
    public let productName: String?
    public let style: RichTextLimitedStyle?
    public let text: String?
    public let url: String?

    public init(
        appId: String? = nil,
        entityId: String? = nil,
        fullSizePreviewEnabled: Bool? = nil,
        iconUrl: String? = nil,
        productName: String? = nil,
        style: RichTextLimitedStyle? = nil,
        text: String? = nil,
        url: String? = nil,
    ) {
        type = "work_object_mention"
        self.appId = appId
        self.entityId = entityId
        self.fullSizePreviewEnabled = fullSizePreviewEnabled
        self.iconUrl = iconUrl
        self.productName = productName
        self.style = style
        self.text = text
        self.url = url
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case appId = "app_id"
        case entityId = "entity_id"
        case fullSizePreviewEnabled = "full_size_preview_enabled"
        case iconUrl = "icon_url"
        case productName = "product_name"
        case style
        case text
        case url
    }
}

public struct RichTextWorkflowMentionElement: Codable, Hashable, Sendable {
    public let type: String
    public let channelId: String?
    public let functionTriggerId: String?
    public let style: RichTextLimitedStyle?
    public let text: String?
    public let ts: String?
    public let url: String?
    public let workflowId: String?

    public init(
        channelId: String? = nil,
        functionTriggerId: String? = nil,
        style: RichTextLimitedStyle? = nil,
        text: String? = nil,
        ts: String? = nil,
        url: String? = nil,
        workflowId: String? = nil,
    ) {
        type = "workflow_mention"
        self.channelId = channelId
        self.functionTriggerId = functionTriggerId
        self.style = style
        self.text = text
        self.ts = ts
        self.url = url
        self.workflowId = workflowId
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case channelId = "channel_id"
        case functionTriggerId = "function_trigger_id"
        case style
        case text
        case ts
        case url
        case workflowId = "workflow_id"
    }
}

public struct RichTextLimitedStyle: Codable, Hashable, Sendable {
    public let bold: Bool?
    public let italic: Bool?
    public let strike: Bool?
    public let highlight: Bool?
    public let clientHighlight: Bool?
    public let underline: Bool?
    public let unlink: Bool?

    public init(
        bold: Bool? = nil,
        italic: Bool? = nil,
        strike: Bool? = nil,
        highlight: Bool? = nil,
        clientHighlight: Bool? = nil,
        underline: Bool? = nil,
        unlink: Bool? = nil,
    ) {
        self.bold = bold
        self.italic = italic
        self.strike = strike
        self.highlight = highlight
        self.clientHighlight = clientHighlight
        self.underline = underline
        self.unlink = unlink
    }

    private enum CodingKeys: String, CodingKey {
        case bold
        case italic
        case strike
        case highlight
        case clientHighlight = "client_highlight"
        case underline
        case unlink
    }
}
