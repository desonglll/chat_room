package com.shinoda.chat.core.models

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

val EchoJson: Json = Json {
    ignoreUnknownKeys = true
    coerceInputValues = true
    isLenient = true
    encodeDefaults = true
}

@Serializable
data class BroadcastFrame(
    @SerialName("message_id") val messageId: String,
    @SerialName("client_message_id") val clientMessageId: String? = null,
    @SerialName("sender_id") val senderId: String? = null,
    val sender: String = "",
    @SerialName("sender_avatar") val senderAvatar: String = "",
    val content: String = "",
    val attachment: Attachment? = null,
    @SerialName("reply_to") val replyTo: ReplyPreview? = null,
    @SerialName("recalled_at") val recalledAt: String? = null,
    @SerialName("edited_at") val editedAt: String? = null,
    val timestamp: String = "",
    @SerialName("favorite_id") val favoriteId: String? = null,
    @SerialName("forwarded_from") val forwardedFrom: ForwardedFrom? = null,
    val reactions: List<MessageReaction> = emptyList(),
    val voice: VoiceNote? = null,
    @SerialName("video_note") val videoNote: VideoNote? = null,
    val silent: Boolean? = null,
    val contact: ContactCard? = null,
    @SerialName("link_preview") val linkPreview: LinkPreview? = null,
    val location: MessageLocation? = null,
    @SerialName("grouped_id") val groupedId: String? = null,
) {
    fun toMessage(roomId: String): ChatMessage = ChatMessage(
        id = messageId,
        roomId = roomId,
        clientMessageId = clientMessageId,
        senderId = senderId,
        sender = sender,
        senderAvatar = senderAvatar,
        content = content,
        attachment = attachment,
        replyTo = replyTo,
        recalledAt = recalledAt,
        editedAt = editedAt,
        createdAt = timestamp,
        favoriteId = favoriteId,
        forwardedFrom = forwardedFrom,
        reactions = reactions,
        voice = voice,
        videoNote = videoNote,
        silent = silent,
        contact = contact,
        linkPreview = linkPreview,
        location = location,
        groupedId = groupedId,
        deliveryState = DeliveryState.SENT,
    )
}

sealed interface ChatServerFrame {
    data class AuthOK(
        val roomName: String,
        val members: List<ChatMember>,
        val participants: List<ChatMember>,
        val readReceipts: List<ReadReceipt>,
        val statuses: List<UserStatusEntry>,
    ) : ChatServerFrame

    data class AuthFail(val reason: String) : ChatServerFrame
    data object HistoryComplete : ChatServerFrame
    data class Broadcast(val frame: BroadcastFrame) : ChatServerFrame
    data class ReadReceiptFrame(
        val userId: String,
        val username: String,
        val messageId: String,
        val readAt: String?,
    ) : ChatServerFrame

    data class MessageRecalled(val messageId: String, val recalledAt: String) : ChatServerFrame
    data class MessagesDeleted(val messageIds: List<String>) : ChatServerFrame
    data class MessageEdited(val messageId: String, val content: String, val editedAt: String) : ChatServerFrame
    data class ReactionChanged(
        val messageId: String,
        val emoji: String,
        val userId: String,
        val active: Boolean,
    ) : ChatServerFrame

    data class Typing(
        val userId: String?,
        val username: String?,
        val action: String,
        val content: String?,
    ) : ChatServerFrame

    data class Presence(val members: List<ChatMember>, val participants: List<ChatMember>) : ChatServerFrame
    data class UserStatusChanged(val userId: String, val status: UserStatus) : ChatServerFrame
    data class ChatUpdated(val chat: Chat) : ChatServerFrame
    data object PinsChanged : ChatServerFrame
    data class LinkPreviewUpdated(val messageId: String, val preview: LinkPreview?) : ChatServerFrame
    data class VoiceListened(val messageId: String) : ChatServerFrame
    data class AIInsight(val insight: ChatAIInsight) : ChatServerFrame
    data class Unknown(val type: String) : ChatServerFrame

    companion object {
        fun decode(raw: String): ChatServerFrame? {
            val env = runCatching { EchoJson.decodeFromString<TypeEnvelope>(raw) }.getOrNull() ?: return null
            return when (env.type) {
                "auth_ok" -> {
                    val f = runCatching { EchoJson.decodeFromString<AuthOkDto>(raw) }.getOrNull()
                    AuthOK(
                        roomName = f?.roomName.orEmpty(),
                        members = f?.members.orEmpty(),
                        participants = f?.participants.orEmpty(),
                        readReceipts = f?.readReceipts.orEmpty(),
                        statuses = f?.statuses.orEmpty(),
                    )
                }
                "auth_fail" -> {
                    val f = runCatching { EchoJson.decodeFromString<AuthFailDto>(raw) }.getOrNull()
                    AuthFail(f?.reason ?: "认证失败")
                }
                "history_complete" -> HistoryComplete
                "broadcast" -> runCatching { Broadcast(EchoJson.decodeFromString<BroadcastFrame>(raw)) }.getOrNull()
                "read_receipt" -> runCatching {
                    val f = EchoJson.decodeFromString<ReadReceiptDto>(raw)
                    ReadReceiptFrame(f.userId, f.username, f.messageId, f.readAt)
                }.getOrNull()
                "message_recalled" -> runCatching {
                    val f = EchoJson.decodeFromString<RecalledDto>(raw)
                    MessageRecalled(f.messageId, f.recalledAt)
                }.getOrNull()
                "messages_deleted" -> runCatching {
                    val f = EchoJson.decodeFromString<MessagesDeletedDto>(raw)
                    MessagesDeleted(f.messageIds)
                }.getOrNull()
                "message_edited" -> runCatching {
                    val f = EchoJson.decodeFromString<EditedDto>(raw)
                    MessageEdited(f.messageId, f.content, f.editedAt)
                }.getOrNull()
                "reaction_changed" -> runCatching {
                    val f = EchoJson.decodeFromString<ReactionChangedDto>(raw)
                    ReactionChanged(f.messageId, f.emoji, f.userId, f.active)
                }.getOrNull()
                "typing" -> {
                    val f = runCatching { EchoJson.decodeFromString<TypingDto>(raw) }.getOrNull()
                    Typing(f?.userId, f?.username, f?.action ?: "typing", f?.content)
                }
                "presence" -> runCatching {
                    val f = EchoJson.decodeFromString<PresenceDto>(raw)
                    Presence(f.members, f.participants)
                }.getOrNull()
                "user_status" -> runCatching {
                    val f = EchoJson.decodeFromString<UserStatusDto>(raw)
                    UserStatusChanged(f.userId, f.status)
                }.getOrNull()
                "chat_updated" -> runCatching {
                    ChatUpdated(EchoJson.decodeFromString<ChatUpdatedDto>(raw).chat)
                }.getOrNull()
                "pins_changed" -> PinsChanged
                "link_preview_updated" -> runCatching {
                    val f = EchoJson.decodeFromString<LinkPreviewDto>(raw)
                    LinkPreviewUpdated(f.messageId, f.preview)
                }.getOrNull()
                "voice_listened" -> runCatching {
                    VoiceListened(EchoJson.decodeFromString<VoiceListenedDto>(raw).messageId)
                }.getOrNull()
                "ai_insight" -> runCatching {
                    AIInsight(EchoJson.decodeFromString<AIInsightDto>(raw).insight)
                }.getOrNull()
                else -> Unknown(env.type)
            }
        }
    }
}

@Serializable
data class AccountMessageEvent(
    @SerialName("message_id") val messageId: String,
    @SerialName("room_id") val roomId: String,
    @SerialName("conversation_kind") val conversationKind: String = "",
    @SerialName("conversation_title") val conversationTitle: String = "",
    @SerialName("sender_id") val senderId: String? = null,
    val sender: String = "",
    val content: String = "",
    @SerialName("attachment_file_name") val attachmentFileName: String? = null,
    @SerialName("media_kind") val mediaKind: String? = null,
    val timestamp: String = "",
    @SerialName("is_mention") val isMention: Boolean = false,
)

@Serializable
data class AccountChatState(
    @SerialName("room_id") val roomId: String,
    @SerialName("unread_count") val unreadCount: Int = 0,
    @SerialName("membership_status") val membershipStatus: String = "active",
    @SerialName("is_locked") val isLocked: Boolean? = null,
    @SerialName("lock_scope") val lockScope: String? = null,
)

sealed interface AccountServerFrame {
    data class NewMessage(val event: AccountMessageEvent) : AccountServerFrame
    data class UnreadCounts(val chats: List<AccountChatState>) : AccountServerFrame
    data class Signal(val type: String) : AccountServerFrame

    companion object {
        fun decode(raw: String): AccountServerFrame? {
            val env = runCatching { EchoJson.decodeFromString<TypeEnvelope>(raw) }.getOrNull() ?: return null
            return when (env.type) {
                "new_message" -> runCatching {
                    NewMessage(EchoJson.decodeFromString<AccountMessageEvent>(raw))
                }.getOrNull()
                "unread_counts" -> runCatching {
                    UnreadCounts(EchoJson.decodeFromString<UnreadCountsDto>(raw).chats)
                }.getOrNull()
                else -> Signal(env.type)
            }
        }
    }
}

@Serializable private data class TypeEnvelope(val type: String = "")
@Serializable private data class AuthOkDto(
    @SerialName("room_name") val roomName: String? = null,
    val members: List<ChatMember>? = null,
    val participants: List<ChatMember>? = null,
    @SerialName("read_receipts") val readReceipts: List<ReadReceipt>? = null,
    val statuses: List<UserStatusEntry>? = null,
)
@Serializable private data class AuthFailDto(val reason: String = "认证失败")
@Serializable private data class ReadReceiptDto(
    @SerialName("user_id") val userId: String,
    val username: String = "",
    @SerialName("message_id") val messageId: String,
    @SerialName("read_at") val readAt: String? = null,
)
@Serializable private data class RecalledDto(
    @SerialName("message_id") val messageId: String,
    @SerialName("recalled_at") val recalledAt: String,
)
@Serializable private data class MessagesDeletedDto(@SerialName("message_ids") val messageIds: List<String>)
@Serializable private data class EditedDto(
    @SerialName("message_id") val messageId: String,
    val content: String,
    @SerialName("edited_at") val editedAt: String,
)
@Serializable private data class ReactionChangedDto(
    @SerialName("message_id") val messageId: String,
    val emoji: String,
    @SerialName("user_id") val userId: String,
    val active: Boolean,
)
@Serializable private data class TypingDto(
    @SerialName("user_id") val userId: String? = null,
    val username: String? = null,
    val action: String? = null,
    val content: String? = null,
)
@Serializable private data class PresenceDto(
    val members: List<ChatMember> = emptyList(),
    val participants: List<ChatMember> = emptyList(),
)
@Serializable private data class UserStatusDto(
    @SerialName("user_id") val userId: String,
    val status: UserStatus,
)
@Serializable private data class ChatUpdatedDto(val chat: Chat)
@Serializable private data class LinkPreviewDto(
    @SerialName("message_id") val messageId: String,
    val preview: LinkPreview? = null,
)
@Serializable private data class VoiceListenedDto(@SerialName("message_id") val messageId: String)
@Serializable private data class AIInsightDto(val insight: ChatAIInsight)
@Serializable private data class UnreadCountsDto(val chats: List<AccountChatState> = emptyList())
