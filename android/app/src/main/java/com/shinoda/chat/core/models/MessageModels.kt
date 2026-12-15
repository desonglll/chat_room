package com.shinoda.chat.core.models

import com.shinoda.chat.core.EchoConfig
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.Transient

@Serializable
data class Attachment(
    val id: String,
    @SerialName("file_name") val fileName: String = "",
    @SerialName("mime_type") val mimeType: String = "application/octet-stream",
    @SerialName("size_bytes") val sizeBytes: Long = 0L,
    @SerialName("download_url") val downloadUrl: String = "",
    @SerialName("is_sensitive") val isSensitive: Boolean = false,
    @SerialName("thumbnail_url") val thumbnailUrl: String? = null,
) {
    val isImage: Boolean
        get() {
            val lower = mimeType.lowercase()
            return lower.startsWith("image/") && !lower.contains("svg")
        }

    val isVideo: Boolean get() = mimeType.lowercase().startsWith("video/")
    val isAudio: Boolean get() = mimeType.lowercase().startsWith("audio/")

    val previewAbsoluteUrl: String
        get() = if (mimeType.lowercase().startsWith("image/gif")) {
            EchoConfig.resolveUrl(downloadUrl)
        } else {
            EchoConfig.resolveUrl(thumbnailUrl ?: downloadUrl)
        }

    val originalAbsoluteUrl: String
        get() = EchoConfig.resolveUrl(downloadUrl)
}

@Serializable
data class ReplyQuote(
    val text: String,
    val offset: Int = 0,
)

@Serializable
data class ReplyPreview(
    @SerialName("message_id") val messageId: String,
    val sender: String = "",
    val content: String = "",
    @SerialName("attachment_file_name") val attachmentFileName: String? = null,
    val recalled: Boolean = false,
    val quote: ReplyQuote? = null,
    @SerialName("quote_modified") val quoteModified: Boolean? = null,
    @SerialName("chat_id") val chatId: String? = null,
    @SerialName("chat_title") val chatTitle: String? = null,
)

@Serializable
data class ForwardedFrom(
    val sender: String = "",
    @SerialName("room_name") val roomName: String = "",
)

@Serializable
data class MessageReaction(
    val emoji: String,
    @SerialName("user_ids") val userIds: List<String> = emptyList(),
)

@Serializable
data class VoiceNote(
    @SerialName("duration_ms") val durationMs: Int = 0,
    val waveform: List<Int> = emptyList(),
    val listened: Boolean = false,
)

@Serializable
data class VideoNote(
    @SerialName("duration_ms") val durationMs: Int = 0,
    val thumbnail: String? = null,
    val listened: Boolean = false,
)

@Serializable
data class ReadReceipt(
    @SerialName("user_id") val userId: String,
    val username: String = "",
    @SerialName("message_id") val messageId: String,
    @SerialName("read_at") val readAt: String? = null,
)

@Serializable
data class MessageReaderEntry(
    @SerialName("user_id") val userId: String,
    val username: String = "",
    @SerialName("display_name") val displayName: String = "",
    @SerialName("avatar_emoji") val avatarEmoji: String = "",
    @SerialName("read_at") val readAt: String? = null,
) {
    val shownName: String get() = displayName.trim().ifEmpty { username }
}

@Serializable
data class MessageReadDetails(
    @SerialName("message_id") val messageId: String,
    @SerialName("total_recipients") val totalRecipients: Int = 0,
    @SerialName("read_count") val readCount: Int = 0,
    @SerialName("read_by") val readBy: List<MessageReaderEntry> = emptyList(),
    @SerialName("unread_by") val unreadBy: List<MessageReaderEntry> = emptyList(),
)

data class MessageReadSummary(
    val readCount: Int,
    val totalRecipients: Int,
)

@Serializable
data class LinkPreview(
    val url: String = "",
    @SerialName("site_name") val siteName: String = "",
    val title: String = "",
    val description: String = "",
    @SerialName("image_url") val imageUrl: String? = null,
)

@Serializable
data class ContactCard(
    @SerialName("user_id") val userId: String? = null,
    val username: String = "",
    @SerialName("display_name") val displayName: String = "",
    @SerialName("avatar_emoji") val avatarEmoji: String = "",
)

@Serializable
data class MessageLocation(
    val latitude: Double,
    val longitude: Double,
    val title: String? = null,
    val address: String? = null,
    @SerialName("updated_at") val updatedAt: String = "",
)

enum class DeliveryState {
    SENDING,
    SENT,
    READ,
    FAILED,
}

@Serializable
data class ChatMessage(
    val id: String,
    @SerialName("room_id") val roomId: String = "",
    @SerialName("client_message_id") val clientMessageId: String? = null,
    @SerialName("sender_id") val senderId: String? = null,
    val sender: String = "",
    @SerialName("sender_avatar") val senderAvatar: String = "",
    val content: String = "",
    val attachment: Attachment? = null,
    @SerialName("reply_to") val replyTo: ReplyPreview? = null,
    @SerialName("recalled_at") val recalledAt: String? = null,
    @SerialName("edited_at") val editedAt: String? = null,
    @SerialName("created_at") val createdAt: String = "",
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
    @Transient val deliveryState: DeliveryState = DeliveryState.SENT,
) {
    val isRecalled: Boolean get() = recalledAt != null
    val isEdited: Boolean get() = editedAt != null
}

@Serializable
data class ChatFileItem(
    @SerialName("message_id") val messageId: String,
    @SerialName("sender_id") val senderId: String? = null,
    val sender: String = "",
    @SerialName("sender_avatar") val senderAvatar: String = "",
    @SerialName("created_at") val createdAt: String = "",
    val attachment: Attachment,
)

@Serializable
data class ChatFilePage(
    val items: List<ChatFileItem> = emptyList(),
    @SerialName("next_before") val nextBefore: String? = null,
)

@Serializable
data class ChatPin(
    val message: ChatMessage,
    @SerialName("pinned_by") val pinnedBy: String = "",
    @SerialName("pinned_at") val pinnedAt: String = "",
)

@Serializable
data class FavoriteItem(
    val id: String,
    val kind: String = "note",
    val title: String = "",
    val content: String = "",
    @SerialName("source_message_id") val sourceMessageId: String? = null,
    @SerialName("source_room_id") val sourceRoomId: String? = null,
    @SerialName("source_sender") val sourceSender: String = "",
    @SerialName("source_room_name") val sourceRoomName: String = "",
    val attachment: Attachment? = null,
    @SerialName("created_at") val createdAt: String = "",
)

@Serializable
data class PushConfigResponse(
    val enabled: Boolean = false,
    @SerialName("apns_enabled") val apnsEnabled: Boolean? = null,
    @SerialName("fcm_enabled") val fcmEnabled: Boolean? = null,
)

@Serializable
data class PushTestResponse(
    val sent: Int = 0,
    val failed: Int = 0,
    val expired: Int = 0,
)
