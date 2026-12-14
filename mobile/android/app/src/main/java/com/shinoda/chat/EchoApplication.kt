package com.shinoda.chat

import android.app.Activity
import android.app.Application
import android.os.Bundle
import com.shinoda.chat.plugins.NotificationHelper
import com.shinoda.chat.push.BackgroundPushPrefs
import com.shinoda.chat.push.EchoBackgroundPushService
import java.util.concurrent.atomic.AtomicInteger

class EchoApplication : Application(), Application.ActivityLifecycleCallbacks {
    private val startedActivities = AtomicInteger(0)

    override fun onCreate() {
        super.onCreate()
        registerActivityLifecycleCallbacks(this)
        NotificationHelper.ensureChannels(this)
        if (BackgroundPushPrefs.shouldRun(this)) {
            EchoBackgroundPushService.ensureRunning(this)
        }
    }

    override fun onActivityStarted(activity: Activity) {
        isAppInForeground = startedActivities.incrementAndGet() > 0
    }

    override fun onActivityStopped(activity: Activity) {
        val count = startedActivities.decrementAndGet().coerceAtLeast(0)
        startedActivities.set(count)
        isAppInForeground = count > 0
    }

    override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) = Unit
    override fun onActivityResumed(activity: Activity) = Unit
    override fun onActivityPaused(activity: Activity) = Unit
    override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) = Unit
    override fun onActivityDestroyed(activity: Activity) = Unit

    companion object {
        @Volatile
        var isAppInForeground: Boolean = false
            private set
    }
}
