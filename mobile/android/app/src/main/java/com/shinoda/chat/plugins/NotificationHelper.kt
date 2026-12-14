package com.shinoda.chat.plugins

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build

/** Manages Android 8+ notification channels matching server FCM `channel_id` values. */
object NotificationHelper {
    const val CHANNEL_DEFAULT = "messages_default"
    const val CHANNEL_SILENT = "messages_silent"

    fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val defaultChannel = NotificationChannel(
            CHANNEL_DEFAULT,
            "Messages",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "Incoming chat messages and mentions"
            enableVibration(true)
            setShowBadge(true)
        }
        val silentChannel = NotificationChannel(
            CHANNEL_SILENT,
            "Silent Messages",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Muted or silent chat notifications"
            setSound(null, null)
            enableVibration(false)
            setShowBadge(true)
        }
        manager.createNotificationChannels(listOf(defaultChannel, silentChannel))
    }

    fun clearNotifications(context: Context, tag: String?) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (tag.isNullOrBlank()) {
            manager.cancelAll()
            return
        }
        for (active in manager.activeNotifications) {
            if (active.tag == tag || active.notification?.group == tag) {
                manager.cancel(active.tag, active.id)
            }
        }
    }
}
