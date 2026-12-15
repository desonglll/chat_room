package com.shinoda.chat.core.network

import com.shinoda.chat.core.models.ChatAIInsight
import com.shinoda.chat.core.models.ChatAnalysisSnapshot
import com.shinoda.chat.core.models.ComposerAssistResponse
import com.shinoda.chat.core.models.DeviceSession
import com.shinoda.chat.core.models.EchoJson
import com.shinoda.chat.core.models.FavoriteItem
import com.shinoda.chat.core.models.FriendRequestView
import com.shinoda.chat.core.models.HybridAskResponse
import com.shinoda.chat.core.models.PrivacyRule
import com.shinoda.chat.core.models.PrivacySettingsResponse
import com.shinoda.chat.core.models.PushConfigResponse
import com.shinoda.chat.core.models.PushTestResponse
import com.shinoda.chat.core.models.SocialUser
import com.shinoda.chat.core.models.UserStatusEntry
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString

// --- Social / Contacts / Favorites ---

suspend fun ApiClient.listFriends(token: String): List<SocialUser> =
    json("GET", "/api/friends", token = token)

suspend fun ApiClient.friendStatuses(token: String): List<UserStatusEntry> =
    json("GET", "/api/friends/statuses", token = token)

suspend fun ApiClient.listFriendRequests(token: String, direction: String = "incoming"): List<FriendRequestView> =
    json("GET", "/api/friend-requests", token = token, query = listOf("direction" to direction))

suspend fun ApiClient.sendFriendRequest(token: String, userId: String) {
    @Serializable data class Payload(@SerialName("user_id") val userId: String)
    send("POST", "/api/friend-requests", token = token, bodyJson = EchoJson.encodeToString(Payload(userId)))
}

suspend fun ApiClient.respondFriendRequest(token: String, userId: String, accept: Boolean) {
    @Serializable data class Payload(val action: String)
    send(
        "PATCH",
        "/api/friend-requests/$userId",
        token = token,
        bodyJson = EchoJson.encodeToString(Payload(if (accept) "accept" else "decline")),
    )
}

suspend fun ApiClient.cancelFriendRequest(token: String, userId: String) {
    send("DELETE", "/api/friend-requests/$userId", token = token)
}

suspend fun ApiClient.removeFriend(token: String, userId: String) {
    send("DELETE", "/api/friends/$userId", token = token)
}

suspend fun ApiClient.setFriendRemark(token: String, userId: String, remark: String) {
    @Serializable data class Payload(val remark: String)
    send("PUT", "/api/friends/$userId/remark", token = token, bodyJson = EchoJson.encodeToString(Payload(remark)))
}

suspend fun ApiClient.listBlocks(token: String): List<SocialUser> =
    json("GET", "/api/blocks", token = token)

suspend fun ApiClient.blockUser(token: String, userId: String) {
    send("PUT", "/api/blocks/$userId", token = token)
}

suspend fun ApiClient.unblockUser(token: String, userId: String) {
    send("DELETE", "/api/blocks/$userId", token = token)
}

suspend fun ApiClient.lookupUserByUsername(token: String, username: String): SocialUser {
    val cleaned = username.trim().removePrefix("@")
    return json("GET", "/api/users/by-username/${encodePath(cleaned)}", token = token)
}

suspend fun ApiClient.searchUsers(token: String, query: String): List<SocialUser> =
    json("GET", "/api/users/search", token = token, query = listOf("q" to query, "limit" to "20"))

suspend fun ApiClient.openDirectChat(token: String, userId: String): String {
    @Serializable data class Payload(@SerialName("user_id") val userId: String)
    @Serializable data class Resp(@SerialName("room_id") val roomId: String)
    val res: Resp = json("POST", "/api/direct-chats", token = token, bodyJson = EchoJson.encodeToString(Payload(userId)))
    return res.roomId
}

// --- Sessions & Privacy ---

suspend fun ApiClient.listDeviceSessions(token: String): List<DeviceSession> =
    json("GET", "/api/users/me/sessions", token = token)

suspend fun ApiClient.revokeDeviceSession(token: String, sessionId: String) {
    send("DELETE", "/api/users/me/sessions/$sessionId", token = token)
}

suspend fun ApiClient.revokeOtherDeviceSessions(token: String) {
    send("DELETE", "/api/users/me/sessions/others", token = token)
}

suspend fun ApiClient.getPrivacySettings(token: String): PrivacySettingsResponse =
    json("GET", "/api/users/me/privacy", token = token)

suspend fun ApiClient.updatePrivacyRule(token: String, key: String, tier: String): PrivacyRule {
    @Serializable data class Payload(
        val tier: String,
        @SerialName("allow_user_ids") val allowUserIds: List<String> = emptyList(),
        @SerialName("deny_user_ids") val denyUserIds: List<String> = emptyList(),
    )
    return json("PUT", "/api/users/me/privacy/$key", token = token, bodyJson = EchoJson.encodeToString(Payload(tier)))
}

// --- Favorites / Saved Messages ---

suspend fun ApiClient.listFavorites(token: String): List<FavoriteItem> =
    json("GET", "/api/favorites", token = token)

suspend fun ApiClient.addFavoriteNote(token: String, content: String): FavoriteItem {
    @Serializable data class Payload(val title: String = "", val content: String)
    return json("POST", "/api/favorites", token = token, bodyJson = EchoJson.encodeToString(Payload("", content)))
}

suspend fun ApiClient.saveMessageToFavorites(token: String, messageId: String) {
    @Serializable data class Payload(@SerialName("message_ids") val messageIds: List<String>)
    send("POST", "/api/favorites/messages", token = token, bodyJson = EchoJson.encodeToString(Payload(listOf(messageId))))
}

suspend fun ApiClient.removeFavorite(token: String, favoriteId: String) {
    send("DELETE", "/api/favorites/$favoriteId", token = token)
}

// --- FCM Native Push ---

suspend fun ApiClient.pushConfig(): PushConfigResponse =
    json("GET", "/api/push/config")

suspend fun ApiClient.registerFcmToken(token: String, fcmToken: String, detailLevel: String) {
    @Serializable data class Payload(
        val transport: String = "fcm",
        val token: String,
        val platform: String = "android",
        @SerialName("detail_level") val detailLevel: String,
    )
    send(
        "POST",
        "/api/push/native/subscriptions",
        token = token,
        bodyJson = EchoJson.encodeToString(Payload(token = fcmToken, detailLevel = detailLevel)),
    )
}

suspend fun ApiClient.updateFcmDetailLevel(token: String, fcmToken: String, detailLevel: String) {
    @Serializable data class Payload(
        val transport: String = "fcm",
        val token: String,
        @SerialName("detail_level") val detailLevel: String,
    )
    send(
        "PATCH",
        "/api/push/native/subscriptions",
        token = token,
        bodyJson = EchoJson.encodeToString(Payload(token = fcmToken, detailLevel = detailLevel)),
    )
}

suspend fun ApiClient.unregisterFcmToken(token: String, fcmToken: String) {
    @Serializable data class Payload(val transport: String = "fcm", val token: String)
    runCatching {
        send("DELETE", "/api/push/native/subscriptions", token = token, bodyJson = EchoJson.encodeToString(Payload(token = fcmToken)))
    }
}

suspend fun ApiClient.sendTestPush(token: String, fcmToken: String?): PushTestResponse {
    @Serializable data class Payload(val endpoint: String? = null)
    val endpoint = fcmToken?.takeIf { it.isNotBlank() }?.let { "fcm:$it" }
    return json("POST", "/api/push/test", token = token, bodyJson = EchoJson.encodeToString(Payload(endpoint)))
}

// --- AI Intelligence ---

suspend fun ApiClient.getChatAnalysis(token: String, roomId: String): ChatAnalysisSnapshot? =
    json("GET", "/api/chats/$roomId/ai/analysis", token = token)

suspend fun ApiClient.refreshChatAnalysis(token: String, roomId: String): ChatAnalysisSnapshot =
    json("POST", "/api/chats/$roomId/ai/analysis/refresh", token = token)

suspend fun ApiClient.askChatAI(token: String, roomId: String, question: String): HybridAskResponse {
    @Serializable data class Payload(val question: String)
    return json("POST", "/api/chats/$roomId/ai/ask", token = token, bodyJson = EchoJson.encodeToString(Payload(question)))
}

suspend fun ApiClient.listChatInsights(token: String, roomId: String): List<ChatAIInsight> =
    json("GET", "/api/chats/$roomId/ai/insights", token = token)

suspend fun ApiClient.generateChatInsight(token: String, roomId: String): ChatAIInsight =
    json("POST", "/api/chats/$roomId/ai/insights/generate", token = token)

suspend fun ApiClient.dismissChatInsight(token: String, roomId: String, insightId: String) {
    send("POST", "/api/chats/$roomId/ai/insights/$insightId/dismiss", token = token)
}

suspend fun ApiClient.composerAssist(
    token: String,
    roomId: String,
    mode: String,
    draft: String = "",
    tone: String = "",
    replyToMessageId: String? = null,
): ComposerAssistResponse {
    @Serializable data class Payload(
        val mode: String,
        val draft: String,
        val tone: String,
        @SerialName("reply_to_message_id") val replyToMessageId: String? = null,
    )
    return json(
        "POST",
        "/api/chats/$roomId/ai/composer-assist",
        token = token,
        bodyJson = EchoJson.encodeToString(Payload(mode, draft, tone, replyToMessageId)),
    )
}
