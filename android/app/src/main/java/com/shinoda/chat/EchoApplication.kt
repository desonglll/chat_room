package com.shinoda.chat

import android.app.Activity
import android.app.Application
import android.os.Bundle
import coil.ImageLoader
import coil.ImageLoaderFactory
import coil.disk.DiskCache
import coil.memory.MemoryCache
import com.shinoda.chat.core.EchoConfig
import com.shinoda.chat.push.NotificationHelper
import okhttp3.OkHttpClient
import java.io.File
import java.util.concurrent.TimeUnit

class EchoApplication : Application(), ImageLoaderFactory {
    private var startedActivities = 0

    override fun onCreate() {
        super.onCreate()
        EchoConfig.init(this)
        NotificationHelper.ensureChannels(this)

        registerActivityLifecycleCallbacks(object : ActivityLifecycleCallbacks {
            override fun onActivityStarted(activity: Activity) {
                startedActivities += 1
                isAppInForeground = startedActivities > 0
                if (startedActivities == 1) {
                    onEnterForeground?.invoke()
                }
            }

            override fun onActivityStopped(activity: Activity) {
                startedActivities = (startedActivities - 1).coerceAtLeast(0)
                isAppInForeground = startedActivities > 0
            }

            override fun onActivityCreated(a: Activity, s: Bundle?) {}
            override fun onActivityResumed(a: Activity) {}
            override fun onActivityPaused(a: Activity) {}
            override fun onActivitySaveInstanceState(a: Activity, outState: Bundle) {}
            override fun onActivityDestroyed(a: Activity) {}
        })
    }

    override fun newImageLoader(): ImageLoader {
        val okHttp = OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .followRedirects(false)
            .addInterceptor { chain ->
                val req = chain.request()
                val token = activeAuthToken
                val isOwnOrigin = req.url.toString().startsWith(EchoConfig.serverOrigin)
                val firstReq = if (!token.isNullOrBlank() && isOwnOrigin) {
                    req.newBuilder().header("Authorization", "Bearer $token").build()
                } else {
                    req
                }
                val resp = chain.proceed(firstReq)
                if (resp.code in setOf(301, 302, 303, 307, 308)) {
                    val loc = resp.header("Location")
                    if (!loc.isNullOrBlank()) {
                        resp.close()
                        val resolved = firstReq.url.resolve(loc)
                        if (resolved != null) {
                            return@addInterceptor chain.proceed(
                                req.newBuilder().url(resolved).removeHeader("Authorization").build(),
                            )
                        }
                    }
                }
                resp
            }
            .build()

        return ImageLoader.Builder(this)
            .okHttpClient(okHttp)
            .crossfade(true)
            .memoryCache {
                MemoryCache.Builder(this).maxSizePercent(0.20).build()
            }
            .diskCache {
                DiskCache.Builder()
                    .directory(File(cacheDir, "echo-image-cache"))
                    .maxSizeBytes(120L * 1024 * 1024)
                    .build()
            }
            .build()
    }

    companion object {
        @Volatile
        var isAppInForeground: Boolean = false
            private set

        @Volatile
        var activeAuthToken: String? = null

        @Volatile
        var onEnterForeground: (() -> Unit)? = null
    }
}
