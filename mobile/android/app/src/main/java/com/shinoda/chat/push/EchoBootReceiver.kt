package com.shinoda.chat.push

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class EchoBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (action == Intent.ACTION_BOOT_COMPLETED || action == Intent.ACTION_MY_PACKAGE_REPLACED) {
            if (BackgroundPushPrefs.shouldRun(context)) {
                EchoBackgroundPushService.ensureRunning(context)
            }
        }
    }
}
