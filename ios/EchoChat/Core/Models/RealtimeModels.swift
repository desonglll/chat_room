import Foundation

nonisolated struct BroadcastFrame: Decodable, Sendable {
    let messageId: String
    let clientMessageId: String?
    let senderId: String?
    let sender: String
    let senderAvatar: String
    let content: String
    let attachment: Attachment?
    let replyTo: ReplyPreview?
    let recalledAt: String?
    let editedAt: String?
    let timestamp: String
    let favoriteId: String?
    let forwardedFrom: ForwardedFrom?
    let reactions: [MessageReaction]
    let voice: VoiceNote?
    let videoNote: VideoNote?
    let silent: Bool?
    let contact: ContactCard?
    let linkPreview: LinkPreview?
    let location: MessageLocation?
    let groupedId: String?

    enum CodingKeys: String, CodingKey {
        case sender, content, attachment, timestamp, reactions, voice, silent, contact, location
        case messageId = "message_id"
        case clientMessageId = "client_message_id"
        case senderId = "sender_id"
        case senderAvatar = "sender_avatar"
        case replyTo = "reply_to"
        case recalledAt = "recalled_at"
        case editedAt = "edited_at"
        case favoriteId = "favorite_id"
        case forwardedFrom = "forwarded_from"
        case videoNote = "video_note"
        case linkPreview = "link_preview"
        case groupedId = "grouped_id"
    }

    func toMessage(roomId: String) -> ChatMessage {
        ChatMessage(
            id: messageId,
            roomId: roomId,
            clientMessageId: clientMessageId,
            senderId: senderId,
            sender: sender,
            senderAvatar: senderAvatar,
            content: content,
            attachment: attachment,
            replyTo: replyTo,
            recalledAt: recalledAt,
            editedAt: editedAt,
            createdAt: timestamp,
            favoriteId: favoriteId,
            forwardedFrom: forwardedFrom,
            reactions: reactions,
            voice: voice,
            videoNote: videoNote,
            silent: silent,
            contact: contact,
            linkPreview: linkPreview,
            location: location,
            groupedId: groupedId,
            deliveryState: .sent
        )
    }
}

nonisolated enum ChatServerFrame: Sendable {
    case authOK(roomName: String, members: [ChatMember], participants: [ChatMember], readReceipts: [ReadReceipt], statuses: [UserStatusEntry])
    case authFail(reason: String)
    case historyComplete
    case broadcast(BroadcastFrame)
    case readReceipt(userId: String, username: String, messageId: String, readAt: String?)
    case messageRecalled(messageId: String, recalledAt: String)
    case messagesDeleted(messageIds: [String])
    case messageEdited(messageId: String, content: String, editedAt: String)
    case reactionChanged(messageId: String, emoji: String, userId: String, active: Bool)
    case typing(userId: String?, username: String?, action: String, content: String?)
    case presence(members: [ChatMember], participants: [ChatMember])
    case userStatus(userId: String, status: UserStatus)
    case chatUpdated(Chat)
    case pinsChanged
    case linkPreviewUpdated(messageId: String, preview: LinkPreview?)
    case voiceListened(messageId: String)
    case aiInsight(ChatAIInsight)
    case unknown(String)

    static func decode(from data: Data) -> ChatServerFrame? {
        guard let envelope = try? JSONDecoder().decode(FrameTypeEnvelope.self, from: data) else {
            return nil
        }
        let decoder = JSONDecoder()
        switch envelope.type {
        case "auth_ok":
            let f = try? decoder.decode(AuthOKFrame.self, from: data)
            return .authOK(
                roomName: f?.roomName ?? "",
                members: f?.members ?? [],
                participants: f?.participants ?? [],
                readReceipts: f?.readReceipts ?? [],
                statuses: f?.statuses ?? []
            )
        case "auth_fail":
            let f = try? decoder.decode(AuthFailFrame.self, from: data)
            return .authFail(reason: f?.reason ?? "认证失败")
        case "history_complete":
            return .historyComplete
        case "broadcast":
            guard let f = try? decoder.decode(BroadcastFrame.self, from: data) else { return nil }
            return .broadcast(f)
        case "read_receipt":
            guard let f = try? decoder.decode(ReadReceiptFrame.self, from: data) else { return nil }
            return .readReceipt(userId: f.userId, username: f.username, messageId: f.messageId, readAt: f.readAt)
        case "message_recalled":
            guard let f = try? decoder.decode(RecalledFrame.self, from: data) else { return nil }
            return .messageRecalled(messageId: f.messageId, recalledAt: f.recalledAt)
        case "messages_deleted":
            guard let f = try? decoder.decode(MessagesDeletedFrame.self, from: data) else { return nil }
            return .messagesDeleted(messageIds: f.messageIds)
        case "message_edited":
            guard let f = try? decoder.decode(EditedFrame.self, from: data) else { return nil }
            return .messageEdited(messageId: f.messageId, content: f.content, editedAt: f.editedAt)
        case "reaction_changed":
            guard let f = try? decoder.decode(ReactionChangedFrame.self, from: data) else { return nil }
            return .reactionChanged(messageId: f.messageId, emoji: f.emoji, userId: f.userId, active: f.active)
        case "typing":
            let f = try? decoder.decode(TypingFrame.self, from: data)
            return .typing(
                userId: f?.userId,
                username: f?.username,
                action: f?.action ?? "typing",
                content: f?.content
            )
        case "presence":
            guard let f = try? decoder.decode(PresenceFrame.self, from: data) else { return nil }
            return .presence(members: f.members, participants: f.participants)
        case "user_status":
            guard let f = try? decoder.decode(UserStatusFrame.self, from: data) else { return nil }
            return .userStatus(userId: f.userId, status: f.status)
        case "chat_updated":
            guard let f = try? decoder.decode(ChatUpdatedFrame.self, from: data) else { return nil }
            return .chatUpdated(f.chat)
        case "pins_changed":
            return .pinsChanged
        case "link_preview_updated":
            guard let f = try? decoder.decode(LinkPreviewUpdatedFrame.self, from: data) else { return nil }
            return .linkPreviewUpdated(messageId: f.messageId, preview: f.preview)
        case "voice_listened":
            guard let f = try? decoder.decode(VoiceListenedFrame.self, from: data) else { return nil }
            return .voiceListened(messageId: f.messageId)
        case "ai_insight":
            guard let f = try? decoder.decode(AIInsightFrame.self, from: data) else { return nil }
            return .aiInsight(f.insight)
        default:
            return .unknown(envelope.type)
        }
    }
}

nonisolated struct AccountMessageEvent: Decodable, Sendable {
    let messageId: String
    let roomId: String
    let conversationKind: String
    let conversationTitle: String
    let senderId: String?
    let sender: String
    let content: String
    let attachmentFileName: String?
    let mediaKind: String?
    let timestamp: String
    let isMention: Bool

    enum CodingKeys: String, CodingKey {
        case sender, content, timestamp
        case messageId = "message_id"
        case roomId = "room_id"
        case conversationKind = "conversation_kind"
        case conversationTitle = "conversation_title"
        case senderId = "sender_id"
        case attachmentFileName = "attachment_file_name"
        case mediaKind = "media_kind"
        case isMention = "is_mention"
    }
}

nonisolated struct AccountChatState: Decodable, Sendable {
    let roomId: String
    let unreadCount: Int
    let membershipStatus: String
    let isLocked: Bool?
    let lockScope: String?

    enum CodingKeys: String, CodingKey {
        case roomId = "room_id"
        case unreadCount = "unread_count"
        case membershipStatus = "membership_status"
        case isLocked = "is_locked"
        case lockScope = "lock_scope"
    }
}

nonisolated enum AccountServerFrame: Sendable {
    case newMessage(AccountMessageEvent)
    case unreadCounts([AccountChatState])
    case signal(String)

    static func decode(from data: Data) -> AccountServerFrame? {
        guard let envelope = try? JSONDecoder().decode(FrameTypeEnvelope.self, from: data) else {
            return nil
        }
        let decoder = JSONDecoder()
        switch envelope.type {
        case "new_message":
            guard let event = try? decoder.decode(AccountMessageEvent.self, from: data) else { return nil }
            return .newMessage(event)
        case "unread_counts":
            guard let snap = try? decoder.decode(UnreadCountsFrame.self, from: data) else { return nil }
            return .unreadCounts(snap.chats)
        default:
            return .signal(envelope.type)
        }
    }
}

// MARK: - Private Decoders

private nonisolated struct FrameTypeEnvelope: Decodable { let type: String }
private nonisolated struct AuthOKFrame: Decodable {
    let roomName: String?
    let members: [ChatMember]?
    let participants: [ChatMember]?
    let readReceipts: [ReadReceipt]?
    let statuses: [UserStatusEntry]?
    enum CodingKeys: String, CodingKey {
        case members, participants, statuses
        case roomName = "room_name"
        case readReceipts = "read_receipts"
    }
}
private nonisolated struct AuthFailFrame: Decodable { let reason: String }
private nonisolated struct ReadReceiptFrame: Decodable {
    let userId: String; let username: String; let messageId: String; let readAt: String?
    enum CodingKeys: String, CodingKey {
        case username
        case userId = "user_id"
        case messageId = "message_id"
        case readAt = "read_at"
    }
}
private nonisolated struct RecalledFrame: Decodable {
    let messageId: String; let recalledAt: String
    enum CodingKeys: String, CodingKey { case messageId = "message_id"; case recalledAt = "recalled_at" }
}
private nonisolated struct MessagesDeletedFrame: Decodable {
    let messageIds: [String]
    enum CodingKeys: String, CodingKey { case messageIds = "message_ids" }
}
private nonisolated struct EditedFrame: Decodable {
    let messageId: String; let content: String; let editedAt: String
    enum CodingKeys: String, CodingKey { case content; case messageId = "message_id"; case editedAt = "edited_at" }
}
private nonisolated struct ReactionChangedFrame: Decodable {
    let messageId: String; let emoji: String; let userId: String; let active: Bool
    enum CodingKeys: String, CodingKey { case emoji, active; case messageId = "message_id"; case userId = "user_id" }
}
private nonisolated struct TypingFrame: Decodable {
    let userId: String?; let username: String?; let action: String?; let content: String?
    enum CodingKeys: String, CodingKey { case username, action, content; case userId = "user_id" }
}
private nonisolated struct PresenceFrame: Decodable { let members: [ChatMember]; let participants: [ChatMember] }
private nonisolated struct UserStatusFrame: Decodable {
    let userId: String; let status: UserStatus
    enum CodingKeys: String, CodingKey { case status; case userId = "user_id" }
}
private nonisolated struct ChatUpdatedFrame: Decodable { let chat: Chat }
private nonisolated struct LinkPreviewUpdatedFrame: Decodable {
    let messageId: String; let preview: LinkPreview?
    enum CodingKeys: String, CodingKey { case preview; case messageId = "message_id" }
}
private nonisolated struct VoiceListenedFrame: Decodable {
    let messageId: String
    enum CodingKeys: String, CodingKey { case messageId = "message_id" }
}
private nonisolated struct AIInsightFrame: Decodable { let insight: ChatAIInsight }
private nonisolated struct UnreadCountsFrame: Decodable { let chats: [AccountChatState] }
