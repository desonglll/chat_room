package com.shinoda.chat.features.chat

import android.content.Context
import com.shinoda.chat.app.AppState
import com.shinoda.chat.core.RecordedVoice
import com.shinoda.chat.core.models.Chat
import com.shinoda.chat.core.models.ChatAIInsight
import com.shinoda.chat.core.models.ChatMember
import com.shinoda.chat.core.models.ChatMessage
import com.shinoda.chat.core.models.ChatPin
import com.shinoda.chat.core.models.ComposerAssistResponse
import com.shinoda.chat.core.models.DeliveryState
import com.shinoda.chat.core.models.GroupLockStatus
import com.shinoda.chat.core.models.MessageReaction
import com.shinoda.chat.core.models.MessageReadSummary
import com.shinoda.chat.core.models.ReadReceipt
import com.shinoda.chat.core.models.ReplyPreview
import com.shinoda.chat.core.models.UserStatus
import com.shinoda.chat.core.models.ChatServerFrame
import com.shinoda.chat.core.network.ChatSocket
import com.shinoda.chat.core.network.SocketConnectionState
import com.shinoda.chat.core.network.composerAssist
import com.shinoda.chat.core.network.dismissChatInsight
import com.shinoda.chat.core.network.listChatInsights
import com.shinoda.chat.core.network.saveMessageToFavorites
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import java.time.Instant
import java.util.UUID

data class LiveTyper(
    val userKey: String,
    val username: String,
    val action: String,
    val content: String,
    val updatedAtMs: Long,
)

class ChatRoomController(
    context: Context,
    val roomId: String,
    val appState: AppState,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val socket = ChatSocket(context.applicationContext)

    private val _messages = MutableStateFlow<List<ChatMessage>>(appState.cache.getMessages(roomId))
    val messages: StateFlow<List<ChatMessage>> = _messages.asStateFlow()

    private val _connection = MutableStateFlow<SocketConnectionState>(SocketConnectionState.Idle)
    val connection: StateFlow<SocketConnectionState> = _connection.asStateFlow()

    private val _chat = MutableStateFlow<Chat?>(
        appState.conversations.value.firstOrNull { it.roomId == roomId }?.group,
    )
    val chat: StateFlow<Chat?> = _chat.asStateFlow()

    private val _onlineMembers = MutableStateFlow<List<ChatMember>>(emptyList())
    val onlineMembers: StateFlow<List<ChatMember>> = _onlineMembers.asStateFlow()

    private val _participants = MutableStateFlow<List<ChatMember>>(emptyList())
    val participants: StateFlow<List<ChatMember>> = _participants.asStateFlow()

    private val _roomStatuses = MutableStateFlow<Map<String, UserStatus>>(emptyMap())
    val roomStatuses: StateFlow<Map<String, UserStatus>> = _roomStatuses.asStateFlow()

    private val _readReceipts = MutableStateFlow<Map<String, ReadReceipt>>(emptyMap())
    val readReceipts: StateFlow<Map<String, ReadReceipt>> = _readReceipts.asStateFlow()

    private val _pins = MutableStateFlow<List<ChatPin>>(emptyList())
    val pins: StateFlow<List<ChatPin>> = _pins.asStateFlow()

    private val _lockStatus = MutableStateFlow<GroupLockStatus?>(null)
    val lockStatus: StateFlow<GroupLockStatus?> = _lockStatus.asStateFlow()

    private val _typers = MutableStateFlow<Map<String, LiveTyper>>(emptyMap())
    val typers: StateFlow<Map<String, LiveTyper>> = _typers.asStateFlow()

    private val _replyTarget = MutableStateFlow<ChatMessage?>(null)
    val replyTarget: StateFlow<ChatMessage?> = _replyTarget.asStateFlow()

    private val _editingMessage = MutableStateFlow<ChatMessage?>(null)
    val editingMessage: StateFlow<ChatMessage?> = _editingMessage.asStateFlow()

    private val _uploadProgress = MutableStateFlow<Float?>(null)
    val uploadProgress: StateFlow<Float?> = _uploadProgress.asStateFlow()

    private val _loadingOlder = MutableStateFlow(false)
    val loadingOlder: StateFlow<Boolean> = _loadingOlder.asStateFlow()

    private val _hasMoreOlder = MutableStateFlow(true)
    val hasMoreOlder: StateFlow<Boolean> = _hasMoreOlder.asStateFlow()

    private val _insights = MutableStateFlow<List<ChatAIInsight>>(emptyList())
    val insights: StateFlow<List<ChatAIInsight>> = _insights.asStateFlow()

    private val _composerAssist = MutableStateFlow<ComposerAssistResponse?>(null)
    val composerAssist: StateFlow<ComposerAssistResponse?> = _composerAssist.asStateFlow()

    private val _assistLoading = MutableStateFlow(false)
    val assistLoading: StateFlow<Boolean> = _assistLoading.asStateFlow()

    private var bufferingHistory = false
    private val historyBuffer = mutableListOf<ChatMessage>()
    private var lastMarkedReadId: String = ""
    private var lastTypingSentAtMs: Long = 0L
    private var lastTypingText: String = ""
    private var typingThrottleJob: Job? = null

    init {
        socket.onStateChange = { st -> _connection.value = st }
        socket.onFrame = { frame -> handleFrame(frame) }
        appState.setActiveChat(roomId)

        val tok = appState.token.value
        if (!tok.isNullOrBlank()) {
            socket.connect(roomId, tok)
            loadInitialMetadata(tok)
        }

        // Expire stale typing previews every 1.5s.
        scope.launch {
            while (true) {
                delay(1500)
                val now = System.currentTimeMillis()
                val cur = _typers.value
                val pruned = cur.filterValues { now - it.updatedAtMs < 6_000L }
                if (pruned.size != cur.size) _typers.value = pruned
            }
        }
    }

    fun dispose() {
        sendTypingUpdate("")
        if (appState.activeChatId == roomId) appState.setActiveChat("")
        socket.disconnect()
        scope.cancel()
    }

    fun reconnect() = socket.reconnectNow()

    private fun loadInitialMetadata(token: String) {
        scope.launch {
            runCatching { appState.api.getChat(token, roomId) }.getOrNull()?.let { _chat.value = it }
        }
        scope.launch {
            runCatching { appState.api.listPins(token, roomId) }.getOrNull()?.let { _pins.value = it }
        }
        scope.launch {
            runCatching { appState.api.getGroupLock(token, roomId) }.getOrNull()?.let { _lockStatus.value = it }
        }
        scope.launch {
            runCatching { appState.api.listChatInsights(token, roomId) }.getOrNull()?.let { list ->
                _insights.value = list.filter { it.status == "active" }
            }
        }
        if (_messages.value.isEmpty()) {
            scope.launch {
                runCatching { appState.api.listMessages(token, roomId, limit = 50) }.getOrNull()?.let { list ->
                    mergeMessages(list)
                }
            }
        }
    }

    fun loadOlderMessages() {
        val tok = appState.token.value ?: return
        if (_loadingOlder.value || !_hasMoreOlder.value) return
        val oldestId = _messages.value.firstOrNull { it.deliveryState != DeliveryState.SENDING }?.id ?: return
        _loadingOlder.value = true
        scope.launch {
            try {
                val older = appState.api.listMessages(tok, roomId, before = oldestId, limit = 50)
                if (older.size < 50) _hasMoreOlder.value = false
                if (older.isNotEmpty()) mergeMessages(older)
            } catch (_: Exception) {
            } finally {
                _loadingOlder.value = false
            }
        }
    }

    fun sendText(raw: String) {
        val content = raw.trim()
        if (content.isEmpty()) return

        val editing = _editingMessage.value
        if (editing != null) {
            socket.sendJson(mapOf("type" to "edit_message", "message_id" to editing.id, "content" to content))
            _editingMessage.value = null
            sendTypingUpdate("")
            return
        }

        val reply = _replyTarget.value
        val clientId = UUID.randomUUID().toString()
        val me = appState.currentUser.value
        val optimistic = ChatMessage(
            id = "local:$clientId",
            roomId = roomId,
            clientMessageId = clientId,
            senderId = me?.id,
            sender = me?.effectiveName ?: "我",
            senderAvatar = me?.avatarEmoji.orEmpty(),
            content = content,
            replyTo = reply?.let {
                ReplyPreview(
                    messageId = it.id,
                    sender = it.sender,
                    content = it.content,
                    attachmentFileName = it.attachment?.fileName,
                    recalled = it.isRecalled,
                )
            },
            createdAt = Instant.now().toString(),
            deliveryState = DeliveryState.SENDING,
        )
        _messages.value = _messages.value + optimistic
        _replyTarget.value = null
        sendTypingUpdate("")

        val sent = socket.sendJson(
            mapOf(
                "type" to "message",
                "content" to content,
                "client_message_id" to clientId,
                "reply_to" to reply?.id,
            ),
        )
        if (!sent) {
            _messages.value = _messages.value.map {
                if (it.id == optimistic.id) it.copy(deliveryState = DeliveryState.FAILED) else it
            }
        }
    }

    fun retryMessage(msg: ChatMessage) {
        if (msg.deliveryState != DeliveryState.FAILED) return
        val cid = msg.clientMessageId ?: UUID.randomUUID().toString()
        _messages.value = _messages.value.map {
            if (it.id == msg.id) it.copy(deliveryState = DeliveryState.SENDING) else it
        }
        val ok = socket.sendJson(
            mapOf(
                "type" to "message",
                "content" to msg.content,
                "client_message_id" to cid,
                "reply_to" to msg.replyTo?.messageId,
            ),
        )
        if (!ok) {
            _messages.value = _messages.value.map {
                if (it.id == msg.id) it.copy(deliveryState = DeliveryState.FAILED) else it
            }
        }
    }

    fun onDraftChanged(text: String) {
        sendTypingUpdate(text)
    }

    private fun sendTypingUpdate(text: String) {
        val trimmed = text.take(512)
        if (trimmed.isEmpty()) {
            typingThrottleJob?.cancel()
            if (lastTypingText.isNotEmpty()) {
                lastTypingText = ""
                socket.sendJson(mapOf("type" to "typing", "action" to "cancel"))
            }
            return
        }
        val now = System.currentTimeMillis()
        val elapsed = now - lastTypingSentAtMs
        if (elapsed >= 180L) {
            lastTypingSentAtMs = now
            lastTypingText = trimmed
            socket.sendJson(mapOf("type" to "typing", "action" to "typing", "content" to trimmed))
        } else {
            typingThrottleJob?.cancel()
            typingThrottleJob = scope.launch {
                delay(180L - elapsed)
                lastTypingSentAtMs = System.currentTimeMillis()
                lastTypingText = trimmed
                socket.sendJson(mapOf("type" to "typing", "action" to "typing", "content" to trimmed))
            }
        }
    }

    fun startReply(msg: ChatMessage) {
        _editingMessage.value = null
        _replyTarget.value = msg
    }

    fun startEdit(msg: ChatMessage) {
        _replyTarget.value = null
        _editingMessage.value = msg
    }

    fun clearComposerMode() {
        _replyTarget.value = null
        _editingMessage.value = null
    }

    fun toggleReaction(messageId: String, emoji: String) {
        socket.sendJson(mapOf("type" to "toggle_reaction", "message_id" to messageId, "emoji" to emoji))
    }

    fun recallMessage(messageId: String) {
        socket.sendJson(mapOf("type" to "recall_message", "message_id" to messageId))
    }

    fun togglePin(msg: ChatMessage) {
        val tok = appState.token.value ?: return
        val pinned = _pins.value.any { it.message.id == msg.id }
        scope.launch {
            runCatching {
                if (pinned) appState.api.unpinMessage(tok, roomId, msg.id)
                else appState.api.pinMessage(tok, roomId, msg.id)
                _pins.value = appState.api.listPins(tok, roomId)
            }
        }
    }

    fun saveToFavorites(messageId: String) {
        val tok = appState.token.value ?: return
        scope.launch {
            runCatching {
                appState.api.saveMessageToFavorites(tok, messageId)
                appState.showToast("已保存到收藏夹")
            }.onFailure {
                appState.showToast("收藏失败：${it.message}")
            }
        }
    }

    fun uploadAttachment(
        bytes: ByteArray,
        fileName: String,
        mimeType: String,
        caption: String = "",
        compressPhoto: Boolean = true,
    ) {
        val tok = appState.token.value ?: return
        val replyId = _replyTarget.value?.id
        _replyTarget.value = null
        _uploadProgress.value = 0.05f
        scope.launch {
            try {
                val msg = appState.uploader.upload(
                    token = tok,
                    chatId = roomId,
                    rawBytes = bytes,
                    fileName = fileName,
                    mimeType = mimeType,
                    caption = caption,
                    replyTo = replyId,
                    compressPhoto = compressPhoto,
                ) { p -> _uploadProgress.value = p }
                mergeMessages(listOf(msg))
            } catch (e: Exception) {
                appState.showToast("上传失败：${e.message}")
            } finally {
                _uploadProgress.value = null
            }
        }
    }

    fun sendVoiceNote(recorded: RecordedVoice) {
        val tok = appState.token.value ?: return
        val replyId = _replyTarget.value?.id
        _replyTarget.value = null
        _uploadProgress.value = 0.35f
        scope.launch {
            try {
                val msg = appState.api.sendVoice(
                    token = tok,
                    chatId = roomId,
                    audioData = recorded.bytes,
                    fileName = recorded.fileName,
                    durationMs = recorded.durationMs,
                    waveform = recorded.waveform,
                    replyTo = replyId,
                )
                mergeMessages(listOf(msg))
            } catch (e: Exception) {
                appState.showToast("语音发送失败：${e.message}")
            } finally {
                _uploadProgress.value = null
            }
        }
    }

    fun dismissInsight(insightId: String) {
        val tok = appState.token.value ?: return
        _insights.value = _insights.value.filterNot { it.id == insightId }
        scope.launch { runCatching { appState.api.dismissChatInsight(tok, roomId, insightId) } }
    }

    fun requestComposerAssist(mode: String, draft: String = "", tone: String = "") {
        val tok = appState.token.value ?: return
        _assistLoading.value = true
        scope.launch {
            try {
                _composerAssist.value = appState.api.composerAssist(
                    token = tok,
                    roomId = roomId,
                    mode = mode,
                    draft = draft,
                    tone = tone,
                    replyToMessageId = _replyTarget.value?.id,
                )
            } catch (e: Exception) {
                appState.showToast("AI 建议暂不可用：${e.message}")
            } finally {
                _assistLoading.value = false
            }
        }
    }

    fun clearComposerAssist() {
        _composerAssist.value = null
    }

    fun markLatestRead() {
        val myId = appState.currentUser.value?.id
        val latest = _messages.value.lastOrNull {
            !it.id.startsWith("local:") && it.senderId != myId
        } ?: return
        if (latest.id == lastMarkedReadId) return
        lastMarkedReadId = latest.id
        socket.sendJson(mapOf("type" to "read", "message_id" to latest.id))
    }

    fun computeReadSummaries(): Map<String, MessageReadSummary> {
        val myId = appState.currentUser.value?.id ?: return emptyMap()
        val msgs = _messages.value
        val indexById = HashMap<String, Int>(msgs.size)
        msgs.forEachIndexed { idx, m -> indexById[m.id] = idx }

        val otherReaders = _readReceipts.value.values.filter { it.userId != myId }
        val totalRecipients = maxOf(
            otherReaders.size,
            (_chat.value?.memberCount ?: _participants.value.size) - 1,
            0,
        )
        if (totalRecipients <= 0) return emptyMap()

        val readerMaxIdx = otherReaders.mapNotNull { indexById[it.messageId] }
        val result = HashMap<String, MessageReadSummary>()
        msgs.forEachIndexed { idx, m ->
            if (m.senderId == myId && !m.id.startsWith("local:")) {
                val readCount = readerMaxIdx.count { it >= idx }
                result[m.id] = MessageReadSummary(readCount = readCount, totalRecipients = totalRecipients)
            }
        }
        return result
    }

    private fun handleFrame(frame: ChatServerFrame) {
        when (frame) {
            is ChatServerFrame.AuthOK -> {
                bufferingHistory = true
                historyBuffer.clear()
                _onlineMembers.value = frame.members
                _participants.value = frame.participants
                _readReceipts.value = frame.readReceipts.associateBy { it.userId }
                val stMap = frame.statuses.associate { it.userId to it.status }
                _roomStatuses.value = stMap
                stMap.forEach { (uid, st) -> appState.updateUserStatus(uid, st) }
            }
            ChatServerFrame.HistoryComplete -> {
                bufferingHistory = false
                if (historyBuffer.isNotEmpty()) {
                    mergeMessages(historyBuffer.toList())
                    historyBuffer.clear()
                }
                markLatestRead()
            }
            is ChatServerFrame.Broadcast -> {
                val msg = frame.frame.toMessage(roomId)
                if (bufferingHistory) {
                    historyBuffer.add(msg)
                } else {
                    mergeMessages(listOf(msg))
                    // Clear sender's live typing banner immediately upon receiving their message.
                    val senderId = msg.senderId
                    if (!senderId.isNullOrBlank() && _typers.value.containsKey(senderId)) {
                        _typers.value = _typers.value - senderId
                    }
                    markLatestRead()
                }
            }
            is ChatServerFrame.ReadReceiptFrame -> {
                _readReceipts.value = _readReceipts.value + (
                    frame.userId to ReadReceipt(frame.userId, frame.username, frame.messageId, frame.readAt)
                )
            }
            is ChatServerFrame.MessageRecalled -> {
                _messages.value = _messages.value.map {
                    if (it.id == frame.messageId) it.copy(recalledAt = frame.recalledAt, content = "", attachment = null)
                    else it
                }
                appState.cache.saveMessages(roomId, _messages.value)
            }
            is ChatServerFrame.MessagesDeleted -> {
                val deleted = frame.messageIds.toSet()
                _messages.value = _messages.value.filterNot { it.id in deleted }
                appState.cache.saveMessages(roomId, _messages.value)
            }
            is ChatServerFrame.MessageEdited -> {
                _messages.value = _messages.value.map {
                    if (it.id == frame.messageId) it.copy(content = frame.content, editedAt = frame.editedAt)
                    else it
                }
                appState.cache.saveMessages(roomId, _messages.value)
            }
            is ChatServerFrame.ReactionChanged -> {
                _messages.value = _messages.value.map { msg ->
                    if (msg.id != frame.messageId) msg
                    else {
                        val list = msg.reactions.toMutableList()
                        val idx = list.indexOfFirst { it.emoji == frame.emoji }
                        if (frame.active) {
                            if (idx >= 0) {
                                val users = (list[idx].userIds + frame.userId).distinct()
                                list[idx] = list[idx].copy(userIds = users)
                            } else {
                                list.add(MessageReaction(frame.emoji, listOf(frame.userId)))
                            }
                        } else if (idx >= 0) {
                            val users = list[idx].userIds.filterNot { it == frame.userId }
                            if (users.isEmpty()) list.removeAt(idx) else list[idx] = list[idx].copy(userIds = users)
                        }
                        msg.copy(reactions = list)
                    }
                }
            }
            is ChatServerFrame.Typing -> {
                val myId = appState.currentUser.value?.id
                if (!frame.userId.isNullOrBlank() && frame.userId == myId) return
                val key = frame.userId ?: frame.username ?: return
                if (frame.action == "cancel") {
                    _typers.value = _typers.value - key
                } else {
                    _typers.value = _typers.value + (
                        key to LiveTyper(
                            userKey = key,
                            username = frame.username ?: "成员",
                            action = frame.action,
                            content = frame.content.orEmpty(),
                            updatedAtMs = System.currentTimeMillis(),
                        )
                    )
                }
            }
            is ChatServerFrame.Presence -> {
                _onlineMembers.value = frame.members
                _participants.value = frame.participants
            }
            is ChatServerFrame.UserStatusChanged -> {
                _roomStatuses.value = _roomStatuses.value + (frame.userId to frame.status)
                appState.updateUserStatus(frame.userId, frame.status)
            }
            is ChatServerFrame.ChatUpdated -> {
                _chat.value = frame.chat
                scope.launch { appState.refreshConversations() }
            }
            ChatServerFrame.PinsChanged -> {
                val tok = appState.token.value ?: return
                scope.launch {
                    runCatching { appState.api.listPins(tok, roomId) }.getOrNull()?.let { _pins.value = it }
                }
            }
            is ChatServerFrame.LinkPreviewUpdated -> {
                _messages.value = _messages.value.map {
                    if (it.id == frame.messageId) it.copy(linkPreview = frame.preview) else it
                }
            }
            is ChatServerFrame.VoiceListened -> {
                _messages.value = _messages.value.map {
                    if (it.id == frame.messageId && it.voice != null) it.copy(voice = it.voice.copy(listened = true))
                    else it
                }
            }
            is ChatServerFrame.AIInsight -> {
                val next = listOf(frame.insight) + _insights.value.filterNot { it.id == frame.insight.id }
                _insights.value = next.take(5)
            }
            is ChatServerFrame.AuthFail, is ChatServerFrame.Unknown -> Unit
        }
    }

    private fun mergeMessages(incoming: List<ChatMessage>) {
        if (incoming.isEmpty()) return
        val byClientId = incoming.mapNotNull { m -> m.clientMessageId?.let { it to m } }.toMap()
        val map = LinkedHashMap<String, ChatMessage>()
        for (existing in _messages.value) {
            if (existing.id.startsWith("local:") && existing.clientMessageId != null && byClientId.containsKey(existing.clientMessageId)) {
                continue
            }
            map[existing.id] = existing
        }
        for (m in incoming) {
            map[m.id] = m
        }
        val sorted = map.values.sortedWith(compareBy<ChatMessage> { it.createdAt }.thenBy { it.id })
        _messages.value = sorted
        appState.cache.saveMessages(roomId, sorted)
    }
}
