package com.shinoda.chat.core.network

import com.shinoda.chat.core.EchoConfig
import com.shinoda.chat.core.models.AuthSession
import com.shinoda.chat.core.models.Chat
import com.shinoda.chat.core.models.ChatFilePage
import com.shinoda.chat.core.models.ChatMembership
import com.shinoda.chat.core.models.ChatMessage
import com.shinoda.chat.core.models.ChatPin
import com.shinoda.chat.core.models.ConversationPreferences
import com.shinoda.chat.core.models.ConversationSummary
import com.shinoda.chat.core.models.EchoJson
import com.shinoda.chat.core.models.GroupLockStatus
import com.shinoda.chat.core.models.InviteJoinResult
import com.shinoda.chat.core.models.InviteLink
import com.shinoda.chat.core.models.InviteLinksView
import com.shinoda.chat.core.models.InvitePreview
import com.shinoda.chat.core.models.MessageReadDetails
import com.shinoda.chat.core.models.PendingGroupInvitation
import com.shinoda.chat.core.models.RoomPresenceSnapshot
import com.shinoda.chat.core.models.User
import com.shinoda.chat.core.models.UsernameCheckResponse
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MultipartBody
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.net.URLEncoder
import java.util.concurrent.TimeUnit

sealed class ApiException(message: String) : Exception(message) {
    class Unauthorized : ApiException("登录状态已过期，请重新登录")
    class HttpStatus(val code: Int, message: String) : ApiException(message.ifBlank { "请求失败 ($code)" })
    class InvalidUrl : ApiException("服务器地址无效")
    class Decoding(detail: String) : ApiException("数据解析失败：$detail")
}

class ApiClient(
    val http: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(20, TimeUnit.SECONDS)
        .readTimeout(35, TimeUnit.SECONDS)
        .writeTimeout(60, TimeUnit.SECONDS)
        .build(),
) {
    private val jsonMedia = "application/json; charset=utf-8".toMediaType()

    suspend fun requestBytes(
        method: String,
        path: String,
        token: String? = null,
        query: List<Pair<String, String>> = emptyList(),
        bodyBytes: ByteArray? = null,
        contentType: String? = null,
    ): Pair<ByteArray, Int> = withContext(Dispatchers.IO) {
        val baseUrl = (EchoConfig.serverOrigin + path).toHttpUrlOrNull() ?: throw ApiException.InvalidUrl()
        val urlBuilder = baseUrl.newBuilder()
        for ((k, v) in query) {
            urlBuilder.addQueryParameter(k, v)
        }
        val reqBuilder = Request.Builder()
            .url(urlBuilder.build())
            .header("Accept", "application/json")
        if (!token.isNullOrBlank()) {
            reqBuilder.header("Authorization", "Bearer $token")
        }
        val requestBody = when {
            bodyBytes != null -> bodyBytes.toRequestBody((contentType ?: "application/json").toMediaType())
            method == "POST" || method == "PUT" || method == "PATCH" -> ByteArray(0).toRequestBody(null)
            else -> null
        }
        reqBuilder.method(method, requestBody)
        http.newCall(reqBuilder.build()).execute().use { resp ->
            val raw = resp.body?.bytes() ?: ByteArray(0)
            if (resp.code == 401) throw ApiException.Unauthorized()
            if (resp.code !in 200..299) {
                throw ApiException.HttpStatus(resp.code, extractErrorMessage(raw))
            }
            raw to resp.code
        }
    }

    suspend inline fun <reified T> json(
        method: String,
        path: String,
        token: String? = null,
        query: List<Pair<String, String>> = emptyList(),
        bodyJson: String? = null,
    ): T {
        val (bytes, _) = requestBytes(
            method = method,
            path = path,
            token = token,
            query = query,
            bodyBytes = bodyJson?.toByteArray(Charsets.UTF_8),
            contentType = if (bodyJson != null) "application/json" else null,
        )
        val text = bytes.toString(Charsets.UTF_8)
        return try {
            EchoJson.decodeFromString<T>(text)
        } catch (err: Exception) {
            throw ApiException.Decoding(err.message ?: "unknown")
        }
    }

    suspend fun send(
        method: String,
        path: String,
        token: String? = null,
        query: List<Pair<String, String>> = emptyList(),
        bodyJson: String? = null,
    ) {
        requestBytes(
            method = method,
            path = path,
            token = token,
            query = query,
            bodyBytes = bodyJson?.toByteArray(Charsets.UTF_8),
            contentType = if (bodyJson != null) "application/json" else null,
        )
    }

    @Serializable
    private data class ErrorBody(val error: String? = null, val message: String? = null)

    private fun extractErrorMessage(data: ByteArray): String {
        val text = data.toString(Charsets.UTF_8).trim()
        val parsed = runCatching { EchoJson.decodeFromString<ErrorBody>(text) }.getOrNull()
        return parsed?.error ?: parsed?.message ?: text
    }

    internal fun encodePath(segment: String): String =
        URLEncoder.encode(segment, "UTF-8").replace("+", "%20")

    // --- Auth & Profile ---

    suspend fun login(username: String, password: String): AuthSession {
        @Serializable data class Payload(val username: String, val password: String)
        return json("POST", "/api/users/login", bodyJson = EchoJson.encodeToString(Payload(username, password)))
    }

    suspend fun register(username: String, displayName: String, password: String): AuthSession {
        @Serializable data class Payload(
            val username: String,
            @SerialName("display_name") val displayName: String,
            val password: String,
        )
        return json(
            "POST",
            "/api/users/register",
            bodyJson = EchoJson.encodeToString(Payload(username, displayName, password)),
        )
    }

    suspend fun logout(token: String) {
        runCatching { send("POST", "/api/users/logout", token = token) }
    }

    suspend fun currentUser(token: String): User = json("GET", "/api/users/me", token = token)

    suspend fun updateProfile(token: String, displayName: String, signature: String, avatarEmoji: String): User {
        @Serializable data class Payload(
            @SerialName("display_name") val displayName: String,
            val signature: String,
            @SerialName("avatar_emoji") val avatarEmoji: String,
        )
        return json(
            "PATCH",
            "/api/users/me",
            token = token,
            bodyJson = EchoJson.encodeToString(Payload(displayName, signature, avatarEmoji)),
        )
    }

    suspend fun checkUsername(token: String, username: String): UsernameCheckResponse =
        json("GET", "/api/users/username/check", token = token, query = listOf("username" to username))

    suspend fun updateUsername(token: String, username: String): User {
        @Serializable data class Payload(val username: String)
        return json("PUT", "/api/users/me/username", token = token, bodyJson = EchoJson.encodeToString(Payload(username)))
    }

    suspend fun changePassword(token: String, currentPassword: String, newPassword: String) {
        @Serializable data class Payload(
            @SerialName("current_password") val currentPassword: String,
            @SerialName("new_password") val newPassword: String,
        )
        send(
            "PUT",
            "/api/users/me/password",
            token = token,
            bodyJson = EchoJson.encodeToString(Payload(currentPassword, newPassword)),
        )
    }

    // --- Conversations & Chats ---

    suspend fun listConversations(token: String): List<ConversationSummary> =
        json("GET", "/api/conversations", token = token)

    suspend fun getChat(token: String, chatId: String): Chat =
        json("GET", "/api/chats/$chatId", token = token)

    suspend fun createGroup(
        token: String,
        title: String,
        description: String = "",
        joinPolicy: String = "open",
        memberUsernames: List<String> = emptyList(),
    ): Chat {
        @Serializable data class Payload(
            val title: String,
            val password: String? = null,
            @SerialName("join_policy") val joinPolicy: String,
            val description: String,
            @SerialName("chat_type") val chatType: String = "group",
            @SerialName("member_usernames") val memberUsernames: List<String>,
        )
        return json(
            "POST",
            "/api/chats",
            token = token,
            bodyJson = EchoJson.encodeToString(Payload(title, null, joinPolicy, description, "group", memberUsernames)),
        )
    }

    suspend fun discoverChats(token: String): List<Chat> =
        json("GET", "/api/chats/discover", token = token)

    suspend fun requestChatJoin(token: String, chatId: String, password: String? = null): ChatMembership {
        @Serializable data class Payload(val password: String? = null)
        return json(
            "POST",
            "/api/chats/$chatId/join-requests",
            token = token,
            bodyJson = EchoJson.encodeToString(Payload(password)),
        )
    }

    suspend fun listMyInvitations(token: String): List<PendingGroupInvitation> =
        json("GET", "/api/users/me/invitations", token = token)

    suspend fun declineMyInvitation(token: String, roomId: String) {
        send("DELETE", "/api/users/me/invitations/$roomId", token = token)
    }

    suspend fun updateChatMember(
        token: String,
        chatId: String,
        userId: String,
        action: String,
        role: String? = null,
    ): ChatMembership {
        @Serializable data class Payload(val action: String, val role: String? = null)
        return json(
            "PATCH",
            "/api/chats/$chatId/members/$userId",
            token = token,
            bodyJson = EchoJson.encodeToString(Payload(action, role)),
        )
    }

    suspend fun updateChat(token: String, chatId: String, title: String, description: String): Chat {
        @Serializable data class Payload(val title: String, val description: String)
        return json(
            "PATCH",
            "/api/chats/$chatId",
            token = token,
            bodyJson = EchoJson.encodeToString(Payload(title, description)),
        )
    }

    suspend fun updateConversationPreferences(
        token: String,
        chatId: String,
        isPinned: Boolean? = null,
        isArchived: Boolean? = null,
        notificationLevel: String? = null,
    ): ConversationPreferences {
        @Serializable data class Payload(
            @SerialName("is_pinned") val isPinned: Boolean? = null,
            @SerialName("is_archived") val isArchived: Boolean? = null,
            @SerialName("notification_level") val notificationLevel: String? = null,
        )
        return json(
            "PATCH",
            "/api/conversations/$chatId/preferences",
            token = token,
            bodyJson = EchoJson.encodeToString(Payload(isPinned, isArchived, notificationLevel)),
        )
    }

    suspend fun getGroupLock(token: String, chatId: String): GroupLockStatus =
        json("GET", "/api/chats/$chatId/lock", token = token)

    suspend fun setGroupLock(token: String, chatId: String, locked: Boolean): GroupLockStatus {
        @Serializable data class Payload(val locked: Boolean)
        return json("PUT", "/api/chats/$chatId/lock", token = token, bodyJson = EchoJson.encodeToString(Payload(locked)))
    }

    suspend fun listChatMembers(token: String, chatId: String): List<ChatMembership> =
        json("GET", "/api/chats/$chatId/members", token = token)

    suspend fun inviteMember(token: String, chatId: String, username: String, direct: Boolean = true): ChatMembership {
        @Serializable data class Payload(val username: String, val direct: Boolean)
        return json(
            "POST",
            "/api/chats/$chatId/invitations",
            token = token,
            bodyJson = EchoJson.encodeToString(Payload(username, direct)),
        )
    }

    suspend fun listInviteLinks(token: String, chatId: String): InviteLinksView =
        json("GET", "/api/chats/$chatId/invite-links", token = token)

    suspend fun createInviteLink(
        token: String,
        chatId: String,
        title: String = "",
        requiresApproval: Boolean = false,
    ): InviteLink {
        @Serializable data class Payload(
            val title: String,
            @SerialName("expires_at") val expiresAt: String? = null,
            @SerialName("usage_limit") val usageLimit: Int? = null,
            @SerialName("requires_approval") val requiresApproval: Boolean,
        )
        return json(
            "POST",
            "/api/chats/$chatId/invite-links",
            token = token,
            bodyJson = EchoJson.encodeToString(Payload(title, null, null, requiresApproval)),
        )
    }

    suspend fun previewInviteLink(token: String, inviteToken: String): InvitePreview =
        json("GET", "/api/invite-links/${encodePath(inviteToken)}", token = token)

    suspend fun joinByInviteLink(token: String, inviteToken: String): InviteJoinResult =
        json("POST", "/api/invite-links/${encodePath(inviteToken)}/join", token = token)

    suspend fun leaveChat(token: String, chatId: String) {
        send("DELETE", "/api/chats/$chatId/members/me", token = token)
    }

    suspend fun deleteChat(token: String, chatId: String) {
        send("DELETE", "/api/chats/$chatId", token = token)
    }

    // --- Messages, Presence, Search, Pins, Files, Forward, Voice ---

    suspend fun listMessages(token: String, chatId: String, before: String = "", limit: Int = 50): List<ChatMessage> {
        val q = mutableListOf("limit" to limit.toString())
        if (before.isNotBlank()) q.add("before" to before)
        return json("GET", "/api/chats/$chatId/messages", token = token, query = q)
    }

    suspend fun getMessageReadReceipts(token: String, chatId: String, messageId: String): MessageReadDetails =
        json("GET", "/api/chats/$chatId/messages/$messageId/reads", token = token)

    suspend fun getRoomPresence(token: String, chatId: String): RoomPresenceSnapshot =
        json("GET", "/api/chats/$chatId/presence", token = token)

    suspend fun searchMessages(token: String, chatId: String, query: String): List<ChatMessage> =
        json("GET", "/api/chats/$chatId/messages/search", token = token, query = listOf("q" to query, "limit" to "50"))

    suspend fun listPins(token: String, chatId: String): List<ChatPin> =
        json("GET", "/api/chats/$chatId/pins", token = token)

    suspend fun pinMessage(token: String, chatId: String, messageId: String) {
        send("POST", "/api/chats/$chatId/pins/$messageId", token = token)
    }

    suspend fun unpinMessage(token: String, chatId: String, messageId: String) {
        send("DELETE", "/api/chats/$chatId/pins/$messageId", token = token)
    }

    suspend fun listChatFiles(token: String, chatId: String, kind: String = "media", limit: Int = 60): ChatFilePage =
        json("GET", "/api/chats/$chatId/files", token = token, query = listOf("kind" to kind, "limit" to limit.toString()))

    suspend fun forwardMessages(token: String, messageIds: List<String>, targetChatIds: List<String>) {
        @Serializable data class Payload(
            @SerialName("message_ids") val messageIds: List<String>,
            @SerialName("target_room_ids") val targetRoomIds: List<String>,
        )
        send("POST", "/api/messages/forward", token = token, bodyJson = EchoJson.encodeToString(Payload(messageIds, targetChatIds)))
    }

    suspend fun sendVoice(
        token: String,
        chatId: String,
        audioData: ByteArray,
        fileName: String,
        durationMs: Int,
        waveform: List<Int>,
        replyTo: String? = null,
    ): ChatMessage = withContext(Dispatchers.IO) {
        val url = (EchoConfig.serverOrigin + "/api/chats/$chatId/voice").toHttpUrlOrNull()
            ?: throw ApiException.InvalidUrl()
        val multipart = MultipartBody.Builder()
            .setType(MultipartBody.FORM)
            .addFormDataPart("file", fileName, audioData.toRequestBody("audio/mp4".toMediaType()))
            .addFormDataPart("waveform", waveform.joinToString(","))
            .addFormDataPart("duration_ms", durationMs.coerceAtLeast(1).toString())
            .apply {
                if (!replyTo.isNullOrBlank()) addFormDataPart("reply_to", replyTo)
            }
            .build()
        val req = Request.Builder()
            .url(url)
            .header("Authorization", "Bearer $token")
            .header("Accept", "application/json")
            .post(multipart)
            .build()
        http.newCall(req).execute().use { resp ->
            val raw = resp.body?.bytes() ?: ByteArray(0)
            if (resp.code == 401) throw ApiException.Unauthorized()
            if (resp.code !in 200..299) throw ApiException.HttpStatus(resp.code, extractErrorMessage(raw))
            EchoJson.decodeFromString<ChatMessage>(raw.toString(Charsets.UTF_8))
        }
    }

    suspend fun markVoiceListened(token: String, messageId: String) {
        runCatching { send("POST", "/api/messages/$messageId/voice/listened", token = token) }
    }
}
