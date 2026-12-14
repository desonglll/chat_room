package com.shinoda.chat.plugins

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.shinoda.chat.MainActivity
import com.shinoda.chat.R
import java.util.LinkedHashSet
import java.util.concurrent.atomic.AtomicInteger

/**
 * Manages Android 8+ high-importance heads-up channels and direct native alert posting
 * (used by both EchoBackgroundPushService and EchoFirebaseMessagingService, plus JS local alerts).
 */
object NotificationHelper {
    const val CHANNEL_URGENT = "messages_urgent_v2"
    const val CHANNEL_SILENT = "messages_silent_v2"
    const val CHANNEL_SERVICE = "echo_background_service"
    private const val CHANNEL_LEGACY_DEFAULT = "messages_default"
    private const val CHANNEL_LEGACY_SILENT = "messages_silent"
    private const val MAX_DEDUPE_IDS = 160

    private val nextNotificationId = AtomicInteger(20_000)
    private val recentMessageIds = LinkedHashSet<String>()
    private val dedupeLock = Any()

    fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        val ringtoneUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
        val audioAttrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION_COMMUNICATION_INSTANT)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

        val urgentChannel = NotificationChannel(
            CHANNEL_URGENT,
            "新消息强提醒",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "聊天新消息与 @提及（横幅、响铃、震动、锁屏显示）"
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 220, 120, 220)
            enableLights(true)
            lightColor = Color.parseColor("#2EA6FF")
            setSound(ringtoneUri, audioAttrs)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            setShowBadge(true)
        }

        val silentChannel = NotificationChannel(
            CHANNEL_SILENT,
            "静音消息",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "免打扰或静音聊天通知"
            setSound(null, null)
            enableVibration(false)
            setShowBadge(true)
        }

        val serviceChannel = NotificationChannel(
            CHANNEL_SERVICE,
            "后台消息连接",
            NotificationManager.IMPORTANCE_MIN,
        ).apply {
            description = "保持后台实时消息通道，确保及时收到提醒"
            setSound(null, null)
            enableVibration(false)
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_SECRET
        }

        val legacyDefault = NotificationChannel(
            CHANNEL_LEGACY_DEFAULT,
            "Messages",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            enableVibration(true)
            setSound(ringtoneUri, audioAttrs)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            setShowBadge(true)
        }

        val legacySilent = NotificationChannel(
            CHANNEL_LEGACY_SILENT,
            "Silent Messages",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            setSound(null, null)
            enableVibration(false)
            setShowBadge(true)
        }

        manager.createNotificationChannels(
            listOf(urgentChannel, silentChannel, serviceChannel, legacyDefault, legacySilent),
        )
    }

    fun hasNotificationPermission(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.POST_NOTIFICATIONS,
        ) == PackageManager.PERMISSION_GRANTED
    }

    fun showStrongMessageNotification(
        context: Context,
        title: String,
        body: String,
        url: String,
        tag: String?,
        messageId: String?,
        silent: Boolean,
    ): Boolean {
        if (!hasNotificationPermission(context)) return false
        if (!messageId.isNullOrBlank() && !recordIfNew(messageId)) {
            return false
        }
        ensureChannels(context)

        val safeTitle = title.trim().ifEmpty { "Echo Chat" }
        val safeBody = body.trim().ifEmpty { "收到一条新消息" }
        val channelId = if (silent) CHANNEL_SILENT else CHANNEL_URGENT

        val deepLinkPath = url.trim().ifEmpty { "/" }.let { if (it.startsWith("/")) it else "/$it" }
        val intent = Intent(context, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            data = Uri.parse("echochat://$deepLinkPath".replace("echochat:///", "echochat://"))
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_NEW_TASK
            putExtra("echo_route_url", deepLinkPath)
        }
        val notifId = nextNotificationId.incrementAndGet()
        val pendingIntent = PendingIntent.getActivity(
            context,
            notifId,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val builder = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(R.drawable.ic_stat_echo)
            .setColor(Color.parseColor("#2EA6FF"))
            .setContentTitle(safeTitle)
            .setContentText(safeBody)
            .setStyle(NotificationCompat.BigTextStyle().bigText(safeBody))
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)
            .setWhen(System.currentTimeMillis())
            .setShowWhen(true)

        if (!tag.isNullOrBlank()) {
            builder.setGroup(tag)
        }

        if (silent) {
            builder.setPriority(NotificationCompat.PRIORITY_LOW)
            builder.setSilent(true)
        } else {
            builder.setPriority(NotificationCompat.PRIORITY_MAX)
            builder.setDefaults(NotificationCompat.DEFAULT_ALL)
            builder.setVibrate(longArrayOf(0, 220, 120, 220))
        }

        try {
            NotificationManagerCompat.from(context).notify(tag, notifId, builder.build())
            if (!silent) {
                wakeScreenBriefly(context)
            }
            return true
        } catch (_: SecurityException) {
            return false
        }
    }

    private fun recordIfNew(messageId: String): Boolean {
        synchronized(dedupeLock) {
            if (!recentMessageIds.add(messageId)) return false
            while (recentMessageIds.size > MAX_DEDUPE_IDS) {
                val iterator = recentMessageIds.iterator()
                if (iterator.hasNext()) {
                    iterator.next()
                    iterator.remove()
                }
            }
            return true
        }
    }

    @Suppress("DEPRECATION")
    private fun wakeScreenBriefly(context: Context) {
        try {
            val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
            if (pm.isInteractive) return
            val lock = pm.newWakeLock(
                PowerManager.SCREEN_DIM_WAKE_LOCK or PowerManager.ACQUIRE_CAUSES_WAKEUP,
                "EchoChat:StrongMessageWake",
            )
            lock.acquire(3_000L)
        } catch (_: Exception) {
            // Best-effort screen wake on lock screen.
        }
    }

    fun clearNotifications(context: Context, tag: String?) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (tag.isNullOrBlank()) {
            // Never cancel our own foreground service keepalive notification.
            for (active in manager.activeNotifications) {
                if (active.id != SERVICE_NOTIFICATION_ID) {
                    manager.cancel(active.tag, active.id)
                }
            }
            return
        }
        for (active in manager.activeNotifications) {
            if (active.id != SERVICE_NOTIFICATION_ID && (active.tag == tag || active.notification?.group == tag)) {
                manager.cancel(active.tag, active.id)
            }
        }
    }

    const val SERVICE_NOTIFICATION_ID = 10_001
}
