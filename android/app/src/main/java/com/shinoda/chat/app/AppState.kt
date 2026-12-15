package com.shinoda.chat.app

import android.content.Context
import com.google.firebase.messaging.FirebaseMessaging
import com.shinoda.chat.EchoApplication
import com.shinoda.chat.core.EchoConfig
import com.shinoda.chat.core.LocalMessageCache
import com.shinoda.chat.core.SecurePrefsStore
import com.shinoda.chat.core.VoiceManager
import com.shinoda.chat.core.models.AccountServerFrame
import com.shinoda.chat.core.models.ConversationSummary
import com.shinoda.chat.core.models.EchoJson
import com.shinoda.chat.core.models.FriendRequestView
import com.shinoda.chat.core.models.SocialUser
import com.shinoda.chat.core.models.User
import com.shinoda.chat.core.models.UserStatus
import com.shinoda.chat.core.network.AccountSocket
import com.shinoda.chat.core.network.ApiClient
import com.shinoda.chat.core.network.ApiException
import com.shinoda.chat.core.network.AttachmentUploader
import com.shinoda.chat.core.network.friendStatuses
import com.shinoda.chat.core.network.listFriendRequests
import com.shinoda.chat.core.network.listFriends
import com.shinoda.chat.core.network.registerFcmToken
import com.shinoda.chat.core.network.sendTestPush
import com.shinoda.chat.core.network.unregisterFcmToken
import com.shinoda.chat.core.network.updateFcmDetailLevel
import com.shinoda.chat.push.BackgroundPushConfig
import com.shinoda.chat.push.BackgroundPushPrefs
import com.shinoda.chat.push.EchoBackgroundPushService
import com.shinoda.chat.push.EchoFirebaseMessagingService
import com.shinoda.chat.push.NotificationHelper
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.serialization.encodeToString

class AppState(val context: Context) {
    private val appContext = context.applicationContext
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    val api = ApiClient()
    val uploader = AttachmentUploader(api)
    val secureStore = SecurePrefsStore(appContext)
    val cache = LocalMessageCache(appContext)
    val voiceManager = VoiceManager(appContext)
    private val accountSocket = AccountSocket(appContext)

    private val _token = MutableStateFlow<String?>(null)
    val token: StateFlow<String?> = _token.asStateFlow()

    private val _currentUser = MutableStateFlow<User?>(null)
    val currentUser: StateFlow<User?> = _currentUser.asStateFlow()

    private val _isHydrating = MutableStateFlow(true)
    val isHydrating: StateFlow<Boolean> = _isHydrating.asStateFlow()

    private val _conversations = MutableStateFlow<List<ConversationSummary>>(emptyList())
    val conversations: StateFlow<List<ConversationSummary>> = _conversations.asStateFlow()

    private val _friends = MutableStateFlow<List<SocialUser>>(emptyList())
    val friends: StateFlow<List<SocialUser>> = _friends.asStateFlow()

    private val _incomingRequests = MutableStateFlow<List<FriendRequestView>>(emptyList())
    val incomingRequests: StateFlow<List<FriendRequestView>> = _incomingRequests.asStateFlow()

    private val _userStatuses = MutableStateFlow<Map<String, UserStatus>>(emptyMap())
    val userStatuses: StateFlow<Map<String, UserStatus>> = _userStatuses.asStateFlow()

    private val _themeMode = MutableStateFlow(EchoConfig.getThemeMode(appContext))
    val themeMode: StateFlow<String> = _themeMode.asStateFlow()

    private val _pushEnabled = MutableStateFlow(BackgroundPushPrefs.load(appContext).enabled)
    val pushEnabled: StateFlow<Boolean> = _pushEnabled.asStateFlow()

    private val _pushDetailLevel = MutableStateFlow(EchoConfig.getPushDetailLevel(appContext))
    val pushDetailLevel: StateFlow<String> = _pushDetailLevel.asStateFlow()

    private val _pendingChatRoute = MutableStateFlow<String?>(null)
    val pendingChatRoute: StateFlow<String?> = _pendingChatRoute.asStateFlow()

    private val _pendingInviteToken = MutableStateFlow<String?>(null)
    val pendingInviteToken: StateFlow<String?> = _pendingInviteToken.asStateFlow()

    private val _toastMessage = MutableStateFlow<String?>(null)
    val toastMessage: StateFlow<String?> = _toastMessage.asStateFlow()

    @Volatile
    var activeChatId: String = ""
        private set

    init {
        accountSocket.onFrame = { frame -> handleAccountFrame(frame) }
        EchoApplication.onEnterForeground = {
            accountSocket.reconnectNow()
            if (_token.value != null) {
                scope.launch { refreshConversations() }
            }
        }
        EchoFirebaseMessagingService.onFcmTokenRefreshed = { fcmToken ->
            val authToken = _token.value
            if (!authToken.isNullOrBlank()) {
                scope.launch {
                    runCatching { api.registerFcmToken(authToken, fcmToken, _pushDetailLevel.value) }
                }
            }
        }
        hydrate()
    }

    private fun hydrate() {
        val savedToken = secureStore.get(KEY_TOKEN)
        val savedUserJson = secureStore.get(KEY_USER)
        if (savedToken.isNullOrBlank()) {
            _isHydrating.value = false
            return
        }
        _token.value = savedToken
        EchoApplication.activeAuthToken = savedToken
        if (!savedUserJson.isNullOrBlank()) {
            runCatching { EchoJson.decodeFromString<User>(savedUserJson) }.getOrNull()?.let {
                _currentUser.value = it
            }
        }
        val cachedConvs = cache.getConversations()
        if (cachedConvs.isNotEmpty()) {
            _conversations.value = cachedConvs
        }
        _isHydrating.value = false

        scope.launch {
            try {
                val freshUser = api.currentUser(savedToken)
                _currentUser.value = freshUser
                secureStore.set(KEY_USER, EchoJson.encodeToString(freshUser))
                onAuthenticated(savedToken, freshUser)
            } catch (_: ApiException.Unauthorized) {
                clearSessionLocal()
            } catch (_: Exception) {
                // Offline startup with valid cached token/user — still start socket to auto-recover.
                _currentUser.value?.let { onAuthenticated(savedToken, it) }
            }
        }
    }

    fun applyAuthSession(token: String, user: User) {
        _token.value = token
        _currentUser.value = user
        EchoApplication.activeAuthToken = token
        secureStore.set(KEY_TOKEN, token)
        secureStore.set(KEY_USER, EchoJson.encodeToString(user))
        onAuthenticated(token, user)
    }

    private fun onAuthenticated(token: String, user: User) {
        accountSocket.connect(token)
        syncBackgroundPushService(token, user.id)
        syncFcmToken(token)
        scope.launch { refreshConversations() }
        scope.launch { refreshContacts() }
    }

    fun updateCurrentUser(user: User) {
        _currentUser.value = user
        secureStore.set(KEY_USER, EchoJson.encodeToString(user))
    }

    fun signOut() {
        val oldToken = _token.value
        val fcmToken = BackgroundPushPrefs.getFcmToken(appContext)
        clearSessionLocal()
        if (!oldToken.isNullOrBlank()) {
            scope.launch {
                if (!fcmToken.isNullOrBlank()) {
                    api.unregisterFcmToken(oldToken, fcmToken)
                }
                api.logout(oldToken)
            }
        }
    }

    private fun clearSessionLocal() {
        accountSocket.disconnect()
        voiceManager.stopPlayback()
        voiceManager.cancelRecording()
        EchoBackgroundPushService.stop(appContext)
        BackgroundPushPrefs.save(
            appContext,
            BackgroundPushConfig(
                enabled = _pushEnabled.value,
                apiBaseUrl = EchoConfig.serverOrigin,
                authToken = "",
                userId = "",
                detailLevel = _pushDetailLevel.value,
                activeChatId = "",
            ),
        )
        EchoApplication.activeAuthToken = null
        secureStore.remove(KEY_TOKEN)
        secureStore.remove(KEY_USER)
        cache.clearAll()
        _token.value = null
        _currentUser.value = null
        _conversations.value = emptyList()
        _friends.value = emptyList()
        _incomingRequests.value = emptyList()
        _userStatuses.value = emptyMap()
    }

    fun setActiveChat(chatId: String) {
        activeChatId = chatId
        BackgroundPushPrefs.updateActiveChat(appContext, chatId)
        if (chatId.isNotBlank()) {
            NotificationHelper.clearNotifications(appContext, "chat:$chatId")
        }
    }

    fun handleDeepLink(route: String?) {
        if (route.isNullOrBlank()) return
        val clean = route.trim()
        when {
            clean.startsWith("/chat/") -> {
                val roomId = clean.removePrefix("/chat/").substringBefore("?").substringBefore("/")
                if (roomId.isNotBlank()) _pendingChatRoute.value = roomId
            }
            clean.startsWith("/joinchat/") -> {
                val invite = clean.removePrefix("/joinchat/").substringBefore("?").substringBefore("/")
                if (invite.isNotBlank()) _pendingInviteToken.value = invite
            }
        }
    }

    fun consumePendingChatRoute(): String? {
        val v = _pendingChatRoute.value
        _pendingChatRoute.value = null
        return v
    }

    fun consumePendingInviteToken(): String? {
        val v = _pendingInviteToken.value
        _pendingInviteToken.value = null
        return v
    }

    fun showToast(message: String) {
        _toastMessage.value = message
    }

    fun clearToast() {
        _toastMessage.value = null
    }

    fun setThemeMode(mode: String) {
        EchoConfig.setThemeMode(appContext, mode)
        _themeMode.value = mode
    }

    fun setPushEnabled(enabled: Boolean) {
        _pushEnabled.value = enabled
        val tok = _token.value.orEmpty()
        val uid = _currentUser.value?.id.orEmpty()
        syncBackgroundPushService(tok, uid)
    }

    fun setPushDetailLevel(level: String) {
        EchoConfig.setPushDetailLevel(appContext, level)
        _pushDetailLevel.value = level
        val tok = _token.value.orEmpty()
        val uid = _currentUser.value?.id.orEmpty()
        syncBackgroundPushService(tok, uid)
        val fcm = BackgroundPushPrefs.getFcmToken(appContext)
        if (tok.isNotBlank() && !fcm.isNullOrBlank()) {
            scope.launch { runCatching { api.updateFcmDetailLevel(tok, fcm, level) } }
        }
    }

    suspend fun triggerTestPush(): String {
        val tok = _token.value ?: return "未登录"
        val fcm = BackgroundPushPrefs.getFcmToken(appContext)
        val localShown = NotificationHelper.showStrongMessageNotification(
            context = appContext,
            title = "Echo Chat 测试提醒",
            body = "原生后台强提醒通道工作正常",
            url = "/",
            tag = "test",
            messageId = "test-${System.currentTimeMillis()}",
            silent = false,
        )
        val remote = runCatching { api.sendTestPush(tok, fcm) }.getOrNull()
        return buildString {
            append(if (localShown) "本地强提醒已触发" else "请先授予通知权限")
            if (remote != null) append(" · FCM 发送 ${remote.sent}")
        }
    }

    fun syncBackgroundPushService(token: String, userId: String) {
        BackgroundPushPrefs.save(
            appContext,
            BackgroundPushConfig(
                enabled = _pushEnabled.value,
                apiBaseUrl = EchoConfig.serverOrigin,
                authToken = token,
                userId = userId,
                detailLevel = _pushDetailLevel.value,
                activeChatId = activeChatId,
            ),
        )
        if (_pushEnabled.value && token.isNotBlank()) {
            EchoBackgroundPushService.ensureRunning(appContext)
        } else {
            EchoBackgroundPushService.stop(appContext)
        }
    }

    private fun syncFcmToken(authToken: String) {
        runCatching {
            FirebaseMessaging.getInstance().token.addOnSuccessListener { fcm ->
                if (!fcm.isNullOrBlank()) {
                    BackgroundPushPrefs.saveFcmToken(appContext, fcm)
                    scope.launch {
                        runCatching { api.registerFcmToken(authToken, fcm, _pushDetailLevel.value) }
                    }
                }
            }
        }
    }

    suspend fun refreshConversations() {
        val tok = _token.value ?: return
        try {
            val list = api.listConversations(tok)
            _conversations.value = list
            cache.saveConversations(list)
        } catch (_: ApiException.Unauthorized) {
            clearSessionLocal()
        } catch (_: Exception) {
        }
    }

    suspend fun refreshContacts() {
        val tok = _token.value ?: return
        runCatching {
            _friends.value = api.listFriends(tok)
        }
        runCatching {
            _incomingRequests.value = api.listFriendRequests(tok, "incoming")
        }
        runCatching {
            val entries = api.friendStatuses(tok)
            val merged = _userStatuses.value.toMutableMap()
            for (entry in entries) merged[entry.userId] = entry.status
            _userStatuses.value = merged
        }
    }

    fun updateUserStatus(userId: String, status: UserStatus) {
        _userStatuses.value = _userStatuses.value + (userId to status)
    }

    private fun handleAccountFrame(frame: AccountServerFrame) {
        when (frame) {
            is AccountServerFrame.UnreadCounts -> {
                val map = frame.chats.associateBy { it.roomId }
                val updated = _conversations.value.map { conv ->
                    val patch = map[conv.roomId]
                    if (patch != null) {
                        conv.copy(
                            unreadCount = patch.unreadCount,
                            isLocked = patch.isLocked ?: conv.isLocked,
                            lockScope = patch.lockScope ?: conv.lockScope,
                        )
                    } else {
                        conv
                    }
                }
                _conversations.value = updated
            }
            is AccountServerFrame.NewMessage -> {
                scope.launch { refreshConversations() }
            }
            is AccountServerFrame.Signal -> {
                if (frame.type == "conversations_changed" || frame.type == "friends_changed") {
                    scope.launch { refreshConversations() }
                    scope.launch { refreshContacts() }
                }
            }
        }
    }

    companion object {
        private const val KEY_TOKEN = "auth_token"
        private const val KEY_USER = "auth_user"
    }
}
