package com.shinoda.chat.push

import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.Network
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.shinoda.chat.EchoApplication
import com.shinoda.chat.MainActivity
import com.shinoda.chat.R
import com.shinoda.chat.plugins.NotificationHelper
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/**
 * Native Android foreground push service connected directly to `/ws/account`.
 * Guarantees reliable, sub-second heads-up strong alerts in the background and on the
 * lock screen even on Mainland China / non-GMS Android devices where FCM is unreachable.
 */
class EchoBackgroundPushService : Service() {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val reconnectAttempt = AtomicInteger(0)
    private var webSocket: WebSocket? = null
    private var connectedToken: String = ""
    private var connectedBaseUrl: String = ""
    private var networkCallback: ConnectivityManager.NetworkCallback? = null

    private val client: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .pingInterval(20, TimeUnit.SECONDS)
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(0, TimeUnit.MILLISECONDS)
            .build()
    }

    private val reconnectRunnable = Runnable { connectIfNeeded(force = true) }

    override fun onCreate() {
        super.onCreate()
        NotificationHelper.ensureChannels(this)
        startForegroundSafely()
        registerNetworkWatcher()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!BackgroundPushPrefs.shouldRun(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        startForegroundSafely()
        connectIfNeeded(force = false)
        return START_STICKY
    }

    override fun onDestroy() {
        mainHandler.removeCallbacks(reconnectRunnable)
        unregisterNetworkWatcher()
        closeSocket()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun startForegroundSafely() {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pi = PendingIntent.getActivity(
            this,
            NotificationHelper.SERVICE_NOTIFICATION_ID,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(this, NotificationHelper.CHANNEL_SERVICE)
            .setSmallIcon(R.drawable.ic_stat_echo)
            .setContentTitle("Echo Chat")
            .setContentText("后台实时消息提醒运行中")
            .setOngoing(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .setContentIntent(pi)
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NotificationHelper.SERVICE_NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_REMOTE_MESSAGING,
            )
        } else {
            startForeground(NotificationHelper.SERVICE_NOTIFICATION_ID, notification)
        }
    }

    private fun connectIfNeeded(force: Boolean) {
        val cfg = BackgroundPushPrefs.load(this)
        if (!cfg.enabled || cfg.authToken.isBlank() || cfg.apiBaseUrl.isBlank()) {
            closeSocket()
            stopSelf()
            return
        }
        if (!force && webSocket != null && connectedToken == cfg.authToken && connectedBaseUrl == cfg.apiBaseUrl) {
            return
        }
        closeSocket()
        connectedToken = cfg.authToken
        connectedBaseUrl = cfg.apiBaseUrl

        val wsUrl = buildAccountWsUrl(cfg.apiBaseUrl)
        val request = Request.Builder().url(wsUrl).build()
        webSocket = client.newWebSocket(
            request,
            object : WebSocketListener() {
                override fun onOpen(ws: WebSocket, response: Response) {
                    reconnectAttempt.set(0)
                    val auth = JSONObject().put("token", cfg.authToken).toString()
                    ws.send(auth)
                }

                override fun onMessage(ws: WebSocket, text: String) {
                    handleServerFrame(text)
                }

                override fun onClosing(ws: WebSocket, code: Int, reason: String) {
                    ws.close(1000, null)
                }

                override fun onClosed(ws: WebSocket, code: Int, reason: String) {
                    if (webSocket === ws) {
                        webSocket = null
                        scheduleReconnect()
                    }
                }

                override fun onFailure(ws: WebSocket, t: Throwable, response: Response?) {
                    if (webSocket === ws) {
                        webSocket = null
                        scheduleReconnect()
                    }
                }
            },
        )
    }

    private fun handleServerFrame(raw: String) {
        try {
            val json = JSONObject(raw)
            if (json.optString("type") != "new_message") return
            val cfg = BackgroundPushPrefs.load(this)
            if (!cfg.enabled) return

            val senderId = json.optString("sender_id", "")
            if (senderId.isNotBlank() && senderId == cfg.userId) return

            val roomId = json.optString("room_id", "")
            if (roomId.isBlank()) return

            // Suppress only when user is actively viewing THIS chat in the foreground.
            // When backgrounded, ALWAYS notify — even for the previously open chat.
            if (EchoApplication.isAppInForeground && cfg.activeChatId == roomId) {
                return
            }

            val messageId = json.optString("message_id", "")
            val sender = json.optString("sender", "新消息")
            val conversationKind = json.optString("conversation_kind", "")
            val conversationTitle = json.optString("conversation_title", "").ifBlank {
                json.optString("room_name", sender)
            }
            val content = json.optString("content", "").trim()
            val attachmentName = json.optString("attachment_file_name", "").trim()
            val mediaKind = json.optString("media_kind", "").trim()

            val preview = when {
                content.isNotEmpty() -> content
                mediaKind == "photo" || mediaKind == "image" -> "[图片]"
                mediaKind == "voice" -> "[语音消息]"
                mediaKind == "video" -> "[视频]"
                attachmentName.isNotEmpty() -> "[文件] $attachmentName"
                else -> "发来一条新消息"
            }

            val isDirect = conversationKind == "direct" || conversationKind == "private"
            val (title, body) = when (cfg.detailLevel) {
                "minimal" -> "Echo Chat" to "你有一条新消息"
                "sender_only" -> (if (isDirect) sender else conversationTitle) to (if (isDirect) "发来一条新消息" else "$sender 发来一条新消息")
                else -> if (isDirect) {
                    sender to preview
                } else {
                    conversationTitle to "$sender: $preview"
                }
            }

            NotificationHelper.showStrongMessageNotification(
                context = this,
                title = title,
                body = body,
                url = "/chat/$roomId",
                tag = "chat:$roomId",
                messageId = messageId.ifBlank { null },
                silent = false,
            )
        } catch (_: Exception) {
            // Ignore malformed non-message frames.
        }
    }

    private fun scheduleReconnect() {
        if (!BackgroundPushPrefs.shouldRun(this)) return
        val attempt = reconnectAttempt.incrementAndGet().coerceAtMost(5)
        val delayMs = (2_000L shl (attempt - 1)).coerceAtMost(30_000L)
        mainHandler.removeCallbacks(reconnectRunnable)
        mainHandler.postDelayed(reconnectRunnable, delayMs)
    }

    private fun closeSocket() {
        webSocket?.close(1000, "refresh")
        webSocket = null
    }

    private fun buildAccountWsUrl(baseUrl: String): String {
        val trimmed = baseUrl.trim().trimEnd('/')
        val wsBase = when {
            trimmed.startsWith("https://") -> "wss://" + trimmed.removePrefix("https://")
            trimmed.startsWith("http://") -> "ws://" + trimmed.removePrefix("http://")
            else -> "wss://chat.sd-machine.online"
        }
        return "$wsBase/ws/account"
    }

    private fun registerNetworkWatcher() {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                mainHandler.post {
                    if (webSocket == null && BackgroundPushPrefs.shouldRun(this@EchoBackgroundPushService)) {
                        reconnectAttempt.set(0)
                        connectIfNeeded(force = true)
                    }
                }
            }
        }
        networkCallback = cb
        try {
            cm.registerDefaultNetworkCallback(cb)
        } catch (_: Exception) {
            networkCallback = null
        }
    }

    private fun unregisterNetworkWatcher() {
        val cb = networkCallback ?: return
        networkCallback = null
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        try {
            cm.unregisterNetworkCallback(cb)
        } catch (_: Exception) {
        }
    }

    companion object {
        fun ensureRunning(context: Context) {
            if (!BackgroundPushPrefs.shouldRun(context)) {
                stop(context)
                return
            }
            val intent = Intent(context.applicationContext, EchoBackgroundPushService::class.java)
            try {
                ContextCompat.startForegroundService(context.applicationContext, intent)
            } catch (_: Exception) {
                // On Android 12+ if blocked from background start, service will start on next resume.
            }
        }

        fun stop(context: Context) {
            val intent = Intent(context.applicationContext, EchoBackgroundPushService::class.java)
            context.applicationContext.stopService(intent)
        }
    }
}
