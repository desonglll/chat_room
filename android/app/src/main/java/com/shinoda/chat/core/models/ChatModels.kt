package com.shinoda.chat.core.models

import com.shinoda.chat.core.DateFormatting
import com.shinoda.chat.core.EchoConfig
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import java.time.Instant

@Serializable
data class Chat(
    val id: String,
    @SerialName("chat_type") val chatType: String = "group",
    val title: String = "",
    @SerialName("has_password") val hasPassword: Boolean = false,
    @SerialName("creator_user_id") val creatorUserId: String? = null,
    @SerialName("join_policy") val joinPolicy: String = "open",
    @SerialName("avatar_emoji") val avatarEmoji: String = "",
    val description: String = "",
    val username: String? = null,
    @SerialName("is_forum") val isForum: Boolean = false,
    @SerialName("slow_mode_seconds") val slowModeSeconds: Int = 0,
    @SerialName("auto_delete_seconds") val autoDeleteSeconds: Int = 0,
    @SerialName("member_count") val memberCount: Int = 0,
    @SerialName("membership_status") val membershipStatus: String? = null,
    @SerialName("membership_role") val membershipRole: String? = null,
    @SerialName("unread_count") val unreadCount: Int = 0,
    @SerialName("is_locked") val isLocked: Boolean? = null,
    @SerialName("locked_at") val lockedAt: String? = null,
    @SerialName("locked_by") val lockedBy: String? = null,
    @SerialName("lock_scope") val lockScope: String? = null,
    @SerialName("created_at") val createdAt: String = "",
)

@Serializable
data class ConversationPreferences(
    @SerialName("room_id") val roomId: String = "",
    @SerialName("is_pinned") val isPinned: Boolean = false,
    @SerialName("is_archived") val isArchived: Boolean = false,
    @SerialName("notification_level") val notificationLevel: String = "all",
    @SerialName("muted_until") val mutedUntil: String? = null,
    @SerialName("updated_at") val updatedAt: String = "",
) {
    val isMuted: Boolean
        get() {
            if (notificationLevel == "none") return true
            val until = DateFormatting.parseInstant(mutedUntil)
            return until != null && until.isAfter(Instant.now())
        }
}

@Serializable
data class ConversationLastMessage(
    @SerialName("message_id") val messageId: String,
    @SerialName("sender_id") val senderId: String? = null,
    val sender: String = "",
    val content: String = "",
    @SerialName("attachment_file_name") val attachmentFileName: String? = null,
    @SerialName("media_kind") val mediaKind: String? = null,
    val recalled: Boolean = false,
    @SerialName("created_at") val createdAt: String = "",
) {
    val previewText: String
        get() {
            if (recalled) return "消息已撤回"
            val mediaTag = when (mediaKind) {
                "photo" -> "[图片]"
                "video" -> "[视频]"
                "voice" -> "[语音]"
                "video_note" -> "[视频消息]"
                "sticker" -> "[贴纸]"
                "gif" -> "[GIF]"
                "album" -> "[相册]"
                "audio" -> "[音频]"
                "location", "live_location" -> "[位置]"
                "poll" -> "[投票]"
                "contact" -> "[联系人]"
                "file" -> attachmentFileName?.let { "[文件] $it" } ?: "[文件]"
                else -> attachmentFileName?.let { "[文件] $it" } ?: ""
            }
            val trimmed = content.trim()
            return when {
                mediaTag.isNotEmpty() && trimmed.isNotEmpty() -> "$mediaTag $trimmed"
                mediaTag.isNotEmpty() -> mediaTag
                else -> trimmed
            }
        }
}

@Serializable
data class ConversationPeer(
    val id: String,
    val username: String,
    @SerialName("avatar_emoji") val avatarEmoji: String = "",
    @SerialName("display_name") val displayName: String = "",
)

@Serializable
data class ConversationSummary(
    @SerialName("room_id") val roomId: String,
    val kind: String = "group",
    val title: String = "",
    val alias: String = "",
    @SerialName("avatar_emoji") val avatarEmoji: String = "",
    val description: String = "",
    val group: Chat? = null,
    val peer: ConversationPeer? = null,
    @SerialName("unread_count") val unreadCount: Int = 0,
    @SerialName("pending_join_requests") val pendingJoinRequests: Int = 0,
    val preferences: ConversationPreferences = ConversationPreferences(),
    @SerialName("last_message") val lastMessage: ConversationLastMessage? = null,
    @SerialName("is_locked") val isLocked: Boolean? = null,
    @SerialName("locked_at") val lockedAt: String? = null,
    @SerialName("locked_by") val lockedBy: String? = null,
    @SerialName("lock_scope") val lockScope: String? = null,
    @SerialName("last_activity_at") val lastActivityAt: String = "",
    @SerialName("created_at") val createdAt: String = "",
) {
    val displayTitle: String
        get() = when {
            alias.isNotBlank() -> alias
            title.isNotBlank() -> title
            !peer?.displayName.isNullOrBlank() -> peer!!.displayName
            else -> peer?.username ?: "会话"
        }

    val isDirect: Boolean get() = kind == "direct"
    val locked: Boolean get() = (isLocked == true) || (group?.isLocked == true)
}

@Serializable
data class ChatMember(
    @SerialName("user_id") val userId: String,
    val username: String,
    @SerialName("avatar_emoji") val avatarEmoji: String = "",
    @SerialName("connected_at") val connectedAt: String? = null,
    @SerialName("last_active_at") val lastActiveAt: String? = null,
)

@Serializable
data class RoomPresenceMember(
    @SerialName("user_id") val userId: String,
    val username: String,
    @SerialName("display_name") val displayName: String = "",
    @SerialName("avatar_emoji") val avatarEmoji: String = "",
    val state: String = "offline",
    @SerialName("connected_at") val connectedAt: String? = null,
    @SerialName("last_active_at") val lastActiveAt: String? = null,
    @SerialName("typing_action") val typingAction: String? = null,
    @SerialName("typing_content") val typingContent: String? = null,
) {
    val effectiveName: String get() = displayName.ifBlank { username }
}

@Serializable
data class RoomPresenceSnapshot(
    @SerialName("room_id") val roomId: String,
    @SerialName("generated_at") val generatedAt: String = "",
    @SerialName("online_in_room_count") val onlineInRoomCount: Int = 0,
    @SerialName("online_total_count") val onlineTotalCount: Int = 0,
    @SerialName("total_members_count") val totalMembersCount: Int = 0,
    val members: List<RoomPresenceMember> = emptyList(),
)

@Serializable
data class ChatMembership(
    @SerialName("user_id") val userId: String,
    val username: String,
    @SerialName("avatar_emoji") val avatarEmoji: String = "",
    val nickname: String = "",
    val role: String = "member",
    val status: String = "active",
    @SerialName("requested_at") val requestedAt: String = "",
    @SerialName("joined_at") val joinedAt: String? = null,
) {
    val effectiveName: String get() = nickname.ifBlank { username }
}

@Serializable
data class GroupLockStatus(
    @SerialName("room_id") val roomId: String,
    val locked: Boolean,
    @SerialName("locked_at") val lockedAt: String? = null,
    @SerialName("locked_by") val lockedBy: String? = null,
    @SerialName("lock_scope") val lockScope: String? = null,
    @SerialName("can_lock") val canLock: Boolean = false,
    @SerialName("can_unlock") val canUnlock: Boolean = false,
)

@Serializable
data class InviteLink(
    val id: String,
    @SerialName("chat_id") val chatId: String,
    val token: String,
    val title: String = "",
    @SerialName("usage_limit") val usageLimit: Int? = null,
    @SerialName("usage_count") val usageCount: Int = 0,
    @SerialName("requires_approval") val requiresApproval: Boolean = false,
    @SerialName("is_primary") val isPrimary: Boolean = false,
    val state: String = "active",
) {
    val shareUrl: String get() = "${EchoConfig.serverOrigin}/joinchat/$token"
}

@Serializable
data class InviteLinksView(
    val links: List<InviteLink> = emptyList(),
    @SerialName("can_review") val canReview: Boolean = false,
    @SerialName("can_manage_others") val canManageOthers: Boolean = false,
)

@Serializable
data class InvitePreview(
    val title: String = "",
    val description: String = "",
    @SerialName("avatar_emoji") val avatarEmoji: String = "",
    @SerialName("chat_type") val chatType: String = "group",
    @SerialName("member_count") val memberCount: Int = 0,
    @SerialName("requires_approval") val requiresApproval: Boolean = false,
    @SerialName("membership_status") val membershipStatus: String? = null,
    @SerialName("chat_id") val chatId: String? = null,
)

@Serializable
data class InviteJoinResult(
    val status: String,
    @SerialName("chat_id") val chatId: String? = null,
)
