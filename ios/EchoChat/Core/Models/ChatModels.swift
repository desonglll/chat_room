import Foundation

nonisolated struct Chat: Codable, Sendable, Identifiable, Hashable {
    let id: String
    let chatType: String
    let title: String
    let hasPassword: Bool
    let creatorUserId: String?
    let joinPolicy: String
    let avatarEmoji: String
    let description: String
    let username: String?
    let isForum: Bool
    let slowModeSeconds: Int
    let autoDeleteSeconds: Int
    let memberCount: Int
    let membershipStatus: String?
    let membershipRole: String?
    let unreadCount: Int
    let isLocked: Bool?
    let lockedAt: String?
    let lockedBy: String?
    let lockScope: String?
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, title, description, username
        case chatType = "chat_type"
        case hasPassword = "has_password"
        case creatorUserId = "creator_user_id"
        case joinPolicy = "join_policy"
        case avatarEmoji = "avatar_emoji"
        case isForum = "is_forum"
        case slowModeSeconds = "slow_mode_seconds"
        case autoDeleteSeconds = "auto_delete_seconds"
        case memberCount = "member_count"
        case membershipStatus = "membership_status"
        case membershipRole = "membership_role"
        case unreadCount = "unread_count"
        case isLocked = "is_locked"
        case lockedAt = "locked_at"
        case lockedBy = "locked_by"
        case lockScope = "lock_scope"
        case createdAt = "created_at"
    }
}

nonisolated struct ConversationPreferences: Codable, Sendable, Hashable {
    let roomId: String
    var isPinned: Bool
    var isArchived: Bool
    var notificationLevel: String
    var mutedUntil: String?
    var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case roomId = "room_id"
        case isPinned = "is_pinned"
        case isArchived = "is_archived"
        case notificationLevel = "notification_level"
        case mutedUntil = "muted_until"
        case updatedAt = "updated_at"
    }

    var isMuted: Bool {
        if notificationLevel == "none" { return true }
        if let mutedUntil, let until = DateFormatting.parseISO(mutedUntil) {
            return until > Date()
        }
        return false
    }
}

nonisolated struct ConversationLastMessage: Codable, Sendable, Hashable {
    let messageId: String
    let senderId: String?
    let sender: String
    let content: String
    let attachmentFileName: String?
    let mediaKind: String?
    let recalled: Bool
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case sender, content, recalled
        case messageId = "message_id"
        case senderId = "sender_id"
        case attachmentFileName = "attachment_file_name"
        case mediaKind = "media_kind"
        case createdAt = "created_at"
    }

    var previewText: String {
        if recalled { return "消息已撤回" }
        let mediaTag: String
        switch mediaKind {
        case "photo": mediaTag = "[图片]"
        case "video": mediaTag = "[视频]"
        case "voice": mediaTag = "[语音]"
        case "video_note": mediaTag = "[视频消息]"
        case "sticker": mediaTag = "[贴纸]"
        case "gif": mediaTag = "[GIF]"
        case "album": mediaTag = "[相册]"
        case "audio": mediaTag = "[音频]"
        case "location", "live_location": mediaTag = "[位置]"
        case "poll": mediaTag = "[投票]"
        case "contact": mediaTag = "[联系人]"
        case "file": mediaTag = attachmentFileName.map { "[文件] \($0)" } ?? "[文件]"
        default:
            mediaTag = attachmentFileName.map { "[文件] \($0)" } ?? ""
        }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if !mediaTag.isEmpty && !trimmed.isEmpty {
            return "\(mediaTag) \(trimmed)"
        }
        if !mediaTag.isEmpty { return mediaTag }
        return trimmed
    }
}

nonisolated struct ConversationPeer: Codable, Sendable, Hashable {
    let id: String
    let username: String
    let avatarEmoji: String
    let displayName: String

    enum CodingKeys: String, CodingKey {
        case id, username
        case avatarEmoji = "avatar_emoji"
        case displayName = "display_name"
    }
}

nonisolated struct ConversationSummary: Codable, Sendable, Identifiable, Hashable {
    let roomId: String
    let kind: String
    var title: String
    var alias: String
    var avatarEmoji: String
    var description: String
    var group: Chat?
    var peer: ConversationPeer?
    var unreadCount: Int
    var pendingJoinRequests: Int
    var preferences: ConversationPreferences
    var lastMessage: ConversationLastMessage?
    var isLocked: Bool?
    var lockedAt: String?
    var lockedBy: String?
    var lockScope: String?
    var lastActivityAt: String
    var createdAt: String

    var id: String { roomId }

    enum CodingKeys: String, CodingKey {
        case kind, title, alias, description, group, peer, preferences
        case roomId = "room_id"
        case avatarEmoji = "avatar_emoji"
        case unreadCount = "unread_count"
        case pendingJoinRequests = "pending_join_requests"
        case lastMessage = "last_message"
        case isLocked = "is_locked"
        case lockedAt = "locked_at"
        case lockedBy = "locked_by"
        case lockScope = "lock_scope"
        case lastActivityAt = "last_activity_at"
        case createdAt = "created_at"
    }

    var displayTitle: String {
        if !alias.isEmpty { return alias }
        if !title.isEmpty { return title }
        if let peer, !peer.displayName.isEmpty { return peer.displayName }
        return peer?.username ?? "会话"
    }

    var isDirect: Bool { kind == "direct" }
    var locked: Bool { (isLocked ?? false) || (group?.isLocked ?? false) }
}

nonisolated struct ChatMember: Codable, Sendable, Identifiable, Hashable {
    let userId: String
    let username: String
    let avatarEmoji: String
    var connectedAt: String? = nil
    var lastActiveAt: String? = nil

    var id: String { userId }

    enum CodingKeys: String, CodingKey {
        case username
        case userId = "user_id"
        case avatarEmoji = "avatar_emoji"
        case connectedAt = "connected_at"
        case lastActiveAt = "last_active_at"
    }
}

nonisolated struct RoomPresenceMember: Codable, Sendable, Identifiable, Hashable {
    let userId: String
    let username: String
    let displayName: String
    let avatarEmoji: String
    let state: String
    let connectedAt: String?
    let lastActiveAt: String?
    let typingAction: String?
    let typingContent: String?

    var id: String { userId }

    var effectiveName: String {
        displayName.isEmpty ? username : displayName
    }

    enum CodingKeys: String, CodingKey {
        case username, state
        case userId = "user_id"
        case displayName = "display_name"
        case avatarEmoji = "avatar_emoji"
        case connectedAt = "connected_at"
        case lastActiveAt = "last_active_at"
        case typingAction = "typing_action"
        case typingContent = "typing_content"
    }
}

nonisolated struct RoomPresenceSnapshot: Codable, Sendable, Hashable {
    let roomId: String
    let generatedAt: String
    let onlineInRoomCount: Int
    let onlineTotalCount: Int
    let totalMembersCount: Int
    let members: [RoomPresenceMember]

    enum CodingKeys: String, CodingKey {
        case members
        case roomId = "room_id"
        case generatedAt = "generated_at"
        case onlineInRoomCount = "online_in_room_count"
        case onlineTotalCount = "online_total_count"
        case totalMembersCount = "total_members_count"
    }
}

nonisolated struct ChatMembership: Codable, Sendable, Identifiable, Hashable {
    let userId: String
    let username: String
    let avatarEmoji: String
    let nickname: String
    let role: String
    let status: String
    let requestedAt: String
    let joinedAt: String?

    var id: String { userId }

    enum CodingKeys: String, CodingKey {
        case username, nickname, role, status
        case userId = "user_id"
        case avatarEmoji = "avatar_emoji"
        case requestedAt = "requested_at"
        case joinedAt = "joined_at"
    }

    var effectiveName: String {
        nickname.isEmpty ? username : nickname
    }
}

nonisolated struct GroupLockStatus: Codable, Sendable, Hashable {
    let roomId: String
    let locked: Bool
    let lockedAt: String?
    let lockedBy: String?
    let lockScope: String?
    let canLock: Bool
    let canUnlock: Bool

    enum CodingKeys: String, CodingKey {
        case locked
        case roomId = "room_id"
        case lockedAt = "locked_at"
        case lockedBy = "locked_by"
        case lockScope = "lock_scope"
        case canLock = "can_lock"
        case canUnlock = "can_unlock"
    }
}

nonisolated struct InviteLink: Codable, Sendable, Identifiable, Hashable {
    let id: String
    let chatId: String
    let token: String
    let title: String
    let usageLimit: Int?
    let usageCount: Int
    let requiresApproval: Bool
    let isPrimary: Bool
    let state: String

    enum CodingKeys: String, CodingKey {
        case id, token, title, state
        case chatId = "chat_id"
        case usageLimit = "usage_limit"
        case usageCount = "usage_count"
        case requiresApproval = "requires_approval"
        case isPrimary = "is_primary"
    }

    var shareURLString: String {
        "\(EchoConfig.serverOrigin)/joinchat/\(token)"
    }
}

nonisolated struct InviteLinksView: Codable, Sendable {
    let links: [InviteLink]
    let canReview: Bool
    let canManageOthers: Bool

    enum CodingKeys: String, CodingKey {
        case links
        case canReview = "can_review"
        case canManageOthers = "can_manage_others"
    }
}

nonisolated struct InvitePreview: Codable, Sendable {
    let title: String
    let description: String
    let avatarEmoji: String
    let chatType: String
    let memberCount: Int
    let requiresApproval: Bool
    let membershipStatus: String?
    let chatId: String?

    enum CodingKeys: String, CodingKey {
        case title, description
        case avatarEmoji = "avatar_emoji"
        case chatType = "chat_type"
        case memberCount = "member_count"
        case requiresApproval = "requires_approval"
        case membershipStatus = "membership_status"
        case chatId = "chat_id"
    }
}

nonisolated struct InviteJoinResult: Codable, Sendable {
    let status: String
    let chatId: String?

    enum CodingKeys: String, CodingKey {
        case status
        case chatId = "chat_id"
    }
}
