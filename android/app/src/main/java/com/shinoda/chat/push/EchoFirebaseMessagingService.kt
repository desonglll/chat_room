package com.shinoda.chat.push

import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import com.shinoda.chat.EchoApplication

/**
 * Pure native FCM receiver posting high-importance alerts on `messages_urgent_v2`
 * and deduplicating against `EchoBackgroundPushService` by message ID.
 */
class EchoFirebaseMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        super.onNewToken(token)
        BackgroundPushPrefs.saveFcmToken(this, token)
        onFcmTokenRefreshed?.invoke(token)
    }

    override fun onMessageReceived(remoteMessage: RemoteMessage) {
        super.onMessageReceived(remoteMessage)
        val data = remoteMessage.data
        val tag = data["tag"]
        val url = data["url"] ?: "/"
        val silent = data["silent"] == "1"
        val messageId = data["message_id"] ?: remoteMessage.messageId

        val cfg = BackgroundPushPrefs.load(this)
        if (EchoApplication.isAppInForeground && tag != null && tag == "chat:${cfg.activeChatId}") {
            return
        }

        val title = data["title"]?.takeIf { it.isNotBlank() }
            ?: remoteMessage.notification?.title
            ?: "Echo Chat"
        val body = data["body"]?.takeIf { it.isNotBlank() }
            ?: remoteMessage.notification?.body
            ?: "收到一条新消息"

        NotificationHelper.showStrongMessageNotification(
            context = this,
            title = title,
            body = body,
            url = url,
            tag = tag,
            messageId = messageId,
            silent = silent,
        )
    }

    companion object {
        @Volatile
        var onFcmTokenRefreshed: ((String) -> Unit)? = null
    }
}
