package com.shinoda.chat.core.models

import com.shinoda.chat.core.DateFormatting
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
data class User(
    val id: String,
    val username: String,
    @SerialName("avatar_emoji") val avatarEmoji: String = "",
    @SerialName("display_name") val displayName: String = "",
    val signature: String = "",
    val homepage: String = "",
    @SerialName("created_at") val createdAt: String = "",
) {
    val effectiveName: String
        get() = displayName.ifBlank { username }
}

@Serializable
data class AuthSession(
    val token: String,
    val user: User,
    @SerialName("expires_at") val expiresAt: String = "",
)

@Serializable
data class UsernameCheckResponse(
    val available: Boolean,
    val normalized: String = "",
    val reason: String? = null,
)

@Serializable
data class SocialUser(
    val id: String,
    val username: String,
    @SerialName("avatar_emoji") val avatarEmoji: String = "",
    @SerialName("display_name") val displayName: String = "",
    val signature: String = "",
    val remark: String = "",
    val relationship: String = "",
) {
    val effectiveName: String
        get() = when {
            remark.isNotBlank() -> remark
            displayName.isNotBlank() -> displayName
            else -> username
        }
}

@Serializable
data class FriendRequestUser(
    val id: String,
    val username: String,
    @SerialName("avatar_emoji") val avatarEmoji: String = "",
    @SerialName("display_name") val displayName: String = "",
) {
    val effectiveName: String
        get() = displayName.ifBlank { username }
}

@Serializable
data class FriendRequestView(
    val user: FriendRequestUser,
    val direction: String,
    @SerialName("created_at") val createdAt: String = "",
) {
    val key: String get() = "$direction:${user.id}"
}

@Serializable
data class UserStatus(
    val kind: String = "offline",
    @SerialName("last_seen") val lastSeen: String? = null,
) {
    val isOnline: Boolean get() = kind == "online"

    val localizedText: String
        get() = when (kind) {
            "online" -> "在线"
            "offline" -> if (!lastSeen.isNullOrBlank()) "上次在线 ${DateFormatting.chatListTime(lastSeen)}" else "离线"
            "recently" -> "最近在线"
            "within_week" -> "一周内在线"
            "within_month" -> "一月内在线"
            "long_ago" -> "很久以前在线"
            else -> ""
        }
}

@Serializable
data class UserStatusEntry(
    @SerialName("user_id") val userId: String,
    val status: UserStatus,
)

@Serializable
data class DeviceSession(
    val id: String,
    @SerialName("device_name") val deviceName: String = "",
    @SerialName("ip_hint") val ipHint: String? = null,
    @SerialName("created_at") val createdAt: String = "",
    @SerialName("last_used_at") val lastUsedAt: String = "",
    @SerialName("expires_at") val expiresAt: String = "",
    val current: Boolean = false,
)

@Serializable
data class PrivacyUser(
    val id: String,
    val username: String,
    @SerialName("avatar_emoji") val avatarEmoji: String = "",
    @SerialName("display_name") val displayName: String = "",
)

@Serializable
data class PrivacyRule(
    val key: String,
    val tier: String,
    @SerialName("allow_users") val allowUsers: List<PrivacyUser> = emptyList(),
    @SerialName("deny_users") val denyUsers: List<PrivacyUser> = emptyList(),
) {
    val localizedTitle: String
        get() = when (key) {
            "last_seen" -> "最后上线与在线状态"
            "profile_photo" -> "头像可见范围"
            "forwards" -> "转发消息关联我的账号"
            "group_invites" -> "谁可以拉我进群"
            "voice_messages" -> "谁可以给我发语音"
            else -> key
        }
}

@Serializable
data class PrivacySettingsResponse(
    val rules: List<PrivacyRule> = emptyList(),
)

@Serializable
data class PendingGroupInvitation(
    @SerialName("room_id") val roomId: String,
    @SerialName("room_name") val roomName: String = "",
    @SerialName("avatar_emoji") val avatarEmoji: String? = null,
    @SerialName("inviter_name") val inviterName: String? = null,
    @SerialName("created_at") val createdAt: String? = null,
)
