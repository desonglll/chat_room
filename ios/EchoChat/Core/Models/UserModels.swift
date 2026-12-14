import Foundation

nonisolated struct User: Codable, Sendable, Identifiable, Hashable {
    let id: String
    let username: String
    let avatarEmoji: String
    let displayName: String
    let signature: String
    let homepage: String
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, username, signature, homepage
        case avatarEmoji = "avatar_emoji"
        case displayName = "display_name"
        case createdAt = "created_at"
    }

    var effectiveName: String {
        displayName.isEmpty ? username : displayName
    }
}

nonisolated struct AuthSession: Codable, Sendable {
    let token: String
    let user: User
    let expiresAt: String

    enum CodingKeys: String, CodingKey {
        case token, user
        case expiresAt = "expires_at"
    }
}

nonisolated struct UsernameCheckResponse: Codable, Sendable {
    let available: Bool
    let normalized: String
    let reason: String?
}

nonisolated struct SocialUser: Codable, Sendable, Identifiable, Hashable {
    let id: String
    let username: String
    let avatarEmoji: String
    let displayName: String
    let signature: String
    let remark: String
    let relationship: String

    enum CodingKeys: String, CodingKey {
        case id, username, signature, remark, relationship
        case avatarEmoji = "avatar_emoji"
        case displayName = "display_name"
    }

    var effectiveName: String {
        if !remark.isEmpty { return remark }
        if !displayName.isEmpty { return displayName }
        return username
    }
}

nonisolated struct FriendRequestUser: Codable, Sendable, Identifiable, Hashable {
    let id: String
    let username: String
    let avatarEmoji: String
    let displayName: String

    enum CodingKeys: String, CodingKey {
        case id, username
        case avatarEmoji = "avatar_emoji"
        case displayName = "display_name"
    }

    var effectiveName: String {
        displayName.isEmpty ? username : displayName
    }
}

nonisolated struct FriendRequestView: Codable, Sendable, Identifiable, Hashable {
    let user: FriendRequestUser
    let direction: String
    let createdAt: String

    var id: String { "\(direction):\(user.id)" }

    enum CodingKeys: String, CodingKey {
        case user, direction
        case createdAt = "created_at"
    }
}

nonisolated struct UserStatus: Codable, Sendable, Hashable {
    let kind: String
    let lastSeen: String?

    enum CodingKeys: String, CodingKey {
        case kind
        case lastSeen = "last_seen"
    }

    var isOnline: Bool { kind == "online" }

    var localizedText: String {
        switch kind {
        case "online":
            return "在线"
        case "offline":
            if let lastSeen, !lastSeen.isEmpty {
                return "上次在线 \(DateFormatting.chatListTime(lastSeen))"
            }
            return "离线"
        case "recently":
            return "最近在线"
        case "within_week":
            return "一周内在线"
        case "within_month":
            return "一月内在线"
        case "long_ago":
            return "很久以前在线"
        default:
            return ""
        }
    }
}

nonisolated struct UserStatusEntry: Codable, Sendable, Hashable {
    let userId: String
    let status: UserStatus

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case status
    }
}

nonisolated struct DeviceSession: Codable, Sendable, Identifiable, Hashable {
    let id: String
    let deviceName: String
    let ipHint: String?
    let createdAt: String
    let lastUsedAt: String
    let expiresAt: String
    let current: Bool

    enum CodingKeys: String, CodingKey {
        case id, current
        case deviceName = "device_name"
        case ipHint = "ip_hint"
        case createdAt = "created_at"
        case lastUsedAt = "last_used_at"
        case expiresAt = "expires_at"
    }
}

nonisolated struct PrivacyUser: Codable, Sendable, Identifiable, Hashable {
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

nonisolated struct PrivacyRule: Codable, Sendable, Identifiable, Hashable {
    let key: String
    var tier: String
    let allowUsers: [PrivacyUser]
    let denyUsers: [PrivacyUser]

    var id: String { key }

    enum CodingKeys: String, CodingKey {
        case key, tier
        case allowUsers = "allow_users"
        case denyUsers = "deny_users"
    }

    var localizedTitle: String {
        switch key {
        case "last_seen": "最后上线与在线状态"
        case "profile_photo": "头像可见范围"
        case "forwards": "转发消息关联我的账号"
        case "group_invites": "谁可以拉我进群"
        case "voice_messages": "谁可以给我发语音"
        default: key
        }
    }
}

nonisolated struct PrivacySettingsResponse: Codable, Sendable {
    let rules: [PrivacyRule]
}

nonisolated struct PendingGroupInvitation: Codable, Sendable, Identifiable, Hashable {
    let roomId: String
    let roomName: String
    let avatarEmoji: String?
    let inviterName: String?
    let createdAt: String?

    var id: String { roomId }

    enum CodingKeys: String, CodingKey {
        case roomId = "room_id"
        case roomName = "room_name"
        case avatarEmoji = "avatar_emoji"
        case inviterName = "inviter_name"
        case createdAt = "created_at"
    }
}
