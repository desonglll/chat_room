import Foundation

nonisolated struct Attachment: Codable, Sendable, Identifiable, Hashable {
    let id: String
    let fileName: String
    let mimeType: String
    let sizeBytes: Int64
    let downloadURL: String
    let isSensitive: Bool
    let thumbnailURL: String?

    enum CodingKeys: String, CodingKey {
        case id
        case fileName = "file_name"
        case mimeType = "mime_type"
        case sizeBytes = "size_bytes"
        case downloadURL = "download_url"
        case isSensitive = "is_sensitive"
        case thumbnailURL = "thumbnail_url"
    }

    var isImage: Bool {
        let lower = mimeType.lowercased()
        return lower.hasPrefix("image/") && !lower.contains("svg")
    }

    var isVideo: Bool {
        mimeType.lowercased().hasPrefix("video/")
    }

    var isAudio: Bool {
        mimeType.lowercased().hasPrefix("audio/")
    }

    var previewAbsoluteURL: URL? {
        if mimeType.lowercased().hasPrefix("image/gif") {
            return EchoConfig.resolveURL(downloadURL)
        }
        return EchoConfig.resolveURL(thumbnailURL ?? downloadURL)
    }

    var originalAbsoluteURL: URL? {
        EchoConfig.resolveURL(downloadURL)
    }
}

nonisolated struct ReplyQuote: Codable, Sendable, Hashable {
    let text: String
    let offset: Int
}

nonisolated struct ReplyPreview: Codable, Sendable, Hashable {
    let messageId: String
    let sender: String
    let content: String
    let attachmentFileName: String?
    let recalled: Bool
    let quote: ReplyQuote?
    let quoteModified: Bool?
    let chatId: String?
    let chatTitle: String?

    enum CodingKeys: String, CodingKey {
        case sender, content, recalled, quote
        case messageId = "message_id"
        case attachmentFileName = "attachment_file_name"
        case quoteModified = "quote_modified"
        case chatId = "chat_id"
        case chatTitle = "chat_title"
    }
}

nonisolated struct ForwardedFrom: Codable, Sendable, Hashable {
    let sender: String
    let roomName: String

    enum CodingKeys: String, CodingKey {
        case sender
        case roomName = "room_name"
    }
}

nonisolated struct MessageReaction: Codable, Sendable, Hashable {
    let emoji: String
    var userIds: [String]

    enum CodingKeys: String, CodingKey {
        case emoji
        case userIds = "user_ids"
    }
}

nonisolated struct VoiceNote: Codable, Sendable, Hashable {
    let durationMs: Int
    let waveform: [Int]
    var listened: Bool

    enum CodingKeys: String, CodingKey {
        case waveform, listened
        case durationMs = "duration_ms"
    }
}

nonisolated struct VideoNote: Codable, Sendable, Hashable {
    let durationMs: Int
    let thumbnail: String?
    var listened: Bool

    enum CodingKeys: String, CodingKey {
        case thumbnail, listened
        case durationMs = "duration_ms"
    }
}

nonisolated struct ReadReceipt: Codable, Sendable, Hashable {
    let userId: String
    let username: String
    let messageId: String
    let readAt: String?

    enum CodingKeys: String, CodingKey {
        case username
        case userId = "user_id"
        case messageId = "message_id"
        case readAt = "read_at"
    }
}

nonisolated struct MessageReaderEntry: Codable, Sendable, Hashable, Identifiable {
    let userId: String
    let username: String
    let displayName: String
    let avatarEmoji: String
    let readAt: String?

    var id: String { userId }
    var shownName: String { displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? username : displayName }

    enum CodingKeys: String, CodingKey {
        case username
        case userId = "user_id"
        case displayName = "display_name"
        case avatarEmoji = "avatar_emoji"
        case readAt = "read_at"
    }
}

nonisolated struct MessageReadDetails: Codable, Sendable, Hashable {
    let messageId: String
    let totalRecipients: Int
    let readCount: Int
    let readBy: [MessageReaderEntry]
    let unreadBy: [MessageReaderEntry]

    enum CodingKeys: String, CodingKey {
        case messageId = "message_id"
        case totalRecipients = "total_recipients"
        case readCount = "read_count"
        case readBy = "read_by"
        case unreadBy = "unread_by"
    }
}

struct MessageReadSummary: Hashable, Sendable {
    let readCount: Int
    let totalRecipients: Int
}

nonisolated struct LinkPreview: Codable, Sendable, Hashable {
    let url: String
    let siteName: String
    let title: String
    let description: String
    let imageURL: String?

    enum CodingKeys: String, CodingKey {
        case url, title, description
        case siteName = "site_name"
        case imageURL = "image_url"
    }
}

nonisolated struct ContactCard: Codable, Sendable, Hashable {
    let userId: String?
    let username: String
    let displayName: String
    let avatarEmoji: String

    enum CodingKeys: String, CodingKey {
        case username
        case userId = "user_id"
        case displayName = "display_name"
        case avatarEmoji = "avatar_emoji"
    }
}

nonisolated struct MessageLocation: Codable, Sendable, Hashable {
    let latitude: Double
    let longitude: Double
    let title: String?
    let address: String?
    let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case latitude, longitude, title, address
        case updatedAt = "updated_at"
    }
}

nonisolated enum DeliveryState: String, Sendable, Hashable {
    case sending
    case sent
    case read
    case failed
}

nonisolated struct ChatMessage: Codable, Sendable, Identifiable, Hashable {
    let id: String
    let roomId: String
    let clientMessageId: String?
    let senderId: String?
    let sender: String
    let senderAvatar: String
    var content: String
    var attachment: Attachment?
    var replyTo: ReplyPreview?
    var recalledAt: String?
    var editedAt: String?
    let createdAt: String
    var favoriteId: String?
    let forwardedFrom: ForwardedFrom?
    var reactions: [MessageReaction]
    var voice: VoiceNote?
    var videoNote: VideoNote?
    var silent: Bool?
    var contact: ContactCard?
    var linkPreview: LinkPreview?
    var location: MessageLocation?
    var groupedId: String?

    // Local-only delivery state (not encoded on wire).
    var deliveryState: DeliveryState = .sent

    enum CodingKeys: String, CodingKey {
        case id, sender, content, attachment, reactions, voice, silent, contact, location
        case roomId = "room_id"
        case clientMessageId = "client_message_id"
        case senderId = "sender_id"
        case senderAvatar = "sender_avatar"
        case replyTo = "reply_to"
        case recalledAt = "recalled_at"
        case editedAt = "edited_at"
        case createdAt = "created_at"
        case favoriteId = "favorite_id"
        case forwardedFrom = "forwarded_from"
        case videoNote = "video_note"
        case linkPreview = "link_preview"
        case groupedId = "grouped_id"
    }

    var isRecalled: Bool { recalledAt != nil }
    var isEdited: Bool { editedAt != nil }
}

nonisolated struct ChatFileItem: Codable, Sendable, Identifiable, Hashable {
    let messageId: String
    let senderId: String?
    let sender: String
    let senderAvatar: String
    let createdAt: String
    let attachment: Attachment

    var id: String { attachment.id }

    enum CodingKeys: String, CodingKey {
        case sender, attachment
        case messageId = "message_id"
        case senderId = "sender_id"
        case senderAvatar = "sender_avatar"
        case createdAt = "created_at"
    }
}

nonisolated struct ChatFilePage: Codable, Sendable {
    let items: [ChatFileItem]
    let nextBefore: String?

    enum CodingKeys: String, CodingKey {
        case items
        case nextBefore = "next_before"
    }
}

nonisolated struct ChatPin: Codable, Sendable, Identifiable, Hashable {
    let message: ChatMessage
    let pinnedBy: String
    let pinnedAt: String

    var id: String { message.id }

    enum CodingKeys: String, CodingKey {
        case message
        case pinnedBy = "pinned_by"
        case pinnedAt = "pinned_at"
    }
}

nonisolated struct FavoriteItem: Codable, Sendable, Identifiable, Hashable {
    let id: String
    let kind: String
    let title: String
    let content: String
    let sourceMessageId: String?
    let sourceRoomId: String?
    let sourceSender: String
    let sourceRoomName: String
    let attachment: Attachment?
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, kind, title, content, attachment
        case sourceMessageId = "source_message_id"
        case sourceRoomId = "source_room_id"
        case sourceSender = "source_sender"
        case sourceRoomName = "source_room_name"
        case createdAt = "created_at"
    }
}

nonisolated struct PushConfigResponse: Codable, Sendable {
    let enabled: Bool
    let apnsEnabled: Bool?
    let fcmEnabled: Bool?

    enum CodingKeys: String, CodingKey {
        case enabled
        case apnsEnabled = "apns_enabled"
        case fcmEnabled = "fcm_enabled"
    }
}

nonisolated struct PushTestResponse: Codable, Sendable {
    let sent: Int
    let failed: Int
    let expired: Int
}
