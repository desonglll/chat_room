package com.shinoda.chat.plugins

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowManager
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import com.getcapacitor.JSObject
import com.getcapacitor.Plugin
import com.getcapacitor.PluginCall
import com.getcapacitor.PluginMethod
import com.getcapacitor.annotation.CapacitorPlugin
import com.shinoda.chat.MainActivity
import com.shinoda.chat.push.BackgroundPushConfig
import com.shinoda.chat.push.BackgroundPushPrefs
import com.shinoda.chat.push.EchoBackgroundPushService
import java.util.concurrent.Executors

@CapacitorPlugin(name = "EchoNative")
class EchoNativePlugin : Plugin() {
    private val ioExecutor = Executors.newCachedThreadPool()
    private lateinit var secureStore: SecurePrefsStore

    override fun load() {
        secureStore = SecurePrefsStore(context.applicationContext)
    }

    @PluginMethod
    fun getSecureItem(call: PluginCall) {
        val key = call.getString("key")?.takeIf { it.isNotBlank() } ?: run {
            call.reject("Missing key")
            return
        }
        val ret = JSObject()
        val value = secureStore.get(key)
        if (value == null) ret.put("value", JSObject.NULL) else ret.put("value", value)
        call.resolve(ret)
    }

    @PluginMethod
    fun setSecureItem(call: PluginCall) {
        val key = call.getString("key")?.takeIf { it.isNotBlank() }
        val value = call.getString("value")
        if (key == null || value == null) {
            call.reject("Missing key or value")
            return
        }
        try {
            secureStore.set(key, value)
            call.resolve()
        } catch (err: Exception) {
            call.reject("Secure store write failed", err)
        }
    }

    @PluginMethod
    fun removeSecureItem(call: PluginCall) {
        val key = call.getString("key")?.takeIf { it.isNotBlank() } ?: run {
            call.reject("Missing key")
            return
        }
        secureStore.remove(key)
        call.resolve()
    }

    @PluginMethod
    fun saveMediaToGallery(call: PluginCall) {
        val url = call.getString("url")?.takeIf { it.isNotBlank() } ?: run {
            call.reject("Missing url")
            return
        }
        val fileName = call.getString("fileName") ?: "media"
        val mimeType = call.getString("mimeType")
        val authToken = call.getString("authToken")
        ioExecutor.execute {
            val ret = JSObject()
            try {
                val downloaded = NativeMediaSaver.downloadToCache(context, url, fileName, authToken)
                try {
                    val uri = NativeMediaSaver.saveFileToGallery(context, downloaded, fileName, mimeType)
                    ret.put("saved", true)
                    ret.put("uri", uri.toString())
                } finally {
                    downloaded.delete()
                }
            } catch (_: Exception) {
                ret.put("saved", false)
            }
            call.resolve(ret)
        }
    }

    @PluginMethod
    fun saveAndOpenFile(call: PluginCall) {
        val url = call.getString("url")?.takeIf { it.isNotBlank() } ?: run {
            call.reject("Missing url")
            return
        }
        val fileName = call.getString("fileName") ?: "attachment"
        val mimeType = call.getString("mimeType")
        val authToken = call.getString("authToken")
        ioExecutor.execute {
            val ret = JSObject()
            try {
                val downloaded = NativeMediaSaver.downloadToCache(context, url, fileName, authToken)
                activity.runOnUiThread {
                    NativeMediaSaver.shareCachedFile(activity, downloaded, mimeType)
                }
                ret.put("shared", true)
            } catch (_: Exception) {
                ret.put("shared", false)
            }
            call.resolve(ret)
        }
    }

    @PluginMethod
    fun setPrivacyScreen(call: PluginCall) {
        val enabled = call.getBoolean("enabled") ?: false
        activity.runOnUiThread {
            if (enabled) {
                activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            } else {
                activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
            }
            call.resolve()
        }
    }

    @PluginMethod
    fun checkBiometrics(call: PluginCall) {
        val authenticators = BiometricManager.Authenticators.BIOMETRIC_STRONG or
            BiometricManager.Authenticators.BIOMETRIC_WEAK
        val status = BiometricManager.from(context).canAuthenticate(authenticators)
        val available = status == BiometricManager.BIOMETRIC_SUCCESS
        call.resolve(
            JSObject().apply {
                put("available", available)
                put("biometryType", if (available) "biometric" else "none")
            },
        )
    }

    @PluginMethod
    fun authenticateBiometric(call: PluginCall) {
        val reason = call.getString("reason") ?: "Unlock Echo Chat"
        val host = activity as? FragmentActivity ?: run {
            call.resolve(JSObject().put("verified", false))
            return
        }
        host.runOnUiThread {
            val executor = ContextCompat.getMainExecutor(host)
            val prompt = BiometricPrompt(
                host,
                executor,
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                        call.resolve(JSObject().put("verified", true))
                    }

                    override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                        call.resolve(JSObject().put("verified", false))
                    }
                },
            )
            val info = BiometricPrompt.PromptInfo.Builder()
                .setTitle("Echo Chat")
                .setSubtitle(reason)
                .setAllowedAuthenticators(
                    BiometricManager.Authenticators.BIOMETRIC_STRONG or
                        BiometricManager.Authenticators.BIOMETRIC_WEAK or
                        BiometricManager.Authenticators.DEVICE_CREDENTIAL,
                )
                .build()
            prompt.authenticate(info)
        }
    }

    @PluginMethod
    fun setBadgeCount(call: PluginCall) {
        // Do NOT cancelAll() notifications when unread count reaches 0: while backgrounded
        // on an open chat, /ws/account can emit unread_count=0 right as a push arrives.
        // Individual chat notifications are cleared explicitly via clearChatNotifications(tag).
        call.resolve()
    }

    @PluginMethod
    fun clearChatNotifications(call: PluginCall) {
        NotificationHelper.clearNotifications(context, call.getString("tag"))
        call.resolve()
    }

    @PluginMethod
    fun showStrongNotification(call: PluginCall) {
        val title = call.getString("title") ?: "Echo Chat"
        val body = call.getString("body") ?: "收到一条新消息"
        val url = call.getString("url") ?: "/"
        val tag = call.getString("tag")
        val messageId = call.getString("messageId")
        val silent = call.getBoolean("silent") ?: false
        val shown = NotificationHelper.showStrongMessageNotification(
            context = context,
            title = title,
            body = body,
            url = url,
            tag = tag,
            messageId = messageId,
            silent = silent,
        )
        call.resolve(JSObject().put("shown", shown))
    }

    @PluginMethod
    fun syncBackgroundPush(call: PluginCall) {
        val cfg = BackgroundPushConfig(
            enabled = call.getBoolean("enabled") ?: false,
            apiBaseUrl = call.getString("apiBaseUrl") ?: "",
            authToken = call.getString("authToken") ?: "",
            userId = call.getString("userId") ?: "",
            detailLevel = call.getString("detailLevel") ?: "full",
            activeChatId = call.getString("activeChatId") ?: "",
        )
        BackgroundPushPrefs.save(context, cfg)
        if (cfg.enabled && cfg.authToken.isNotBlank() && cfg.apiBaseUrl.isNotBlank()) {
            EchoBackgroundPushService.ensureRunning(context)
        } else {
            EchoBackgroundPushService.stop(context)
        }
        call.resolve()
    }

    @PluginMethod
    fun syncNativeTheme(call: PluginCall) {
        val bg = call.getString("bg") ?: "#FFFFFF"
        val isDark = call.getBoolean("isDark") ?: false
        activity.runOnUiThread {
            (activity as? MainActivity)?.syncWindowTheme(bg, isDark)
            call.resolve()
        }
    }

    @PluginMethod
    fun requestBatteryOptimizationExemption(call: PluginCall) {
        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
        val ignoring = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && pm != null) {
            pm.isIgnoringBatteryOptimizations(context.packageName)
        } else {
            true
        }
        if (!ignoring && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                    data = Uri.parse("package:${context.packageName}")
                }
                activity.startActivity(intent)
            } catch (_: Exception) {
            }
        }
        call.resolve(JSObject().put("ignoring", ignoring))
    }

    @PluginMethod
    fun configureAudioSession(call: PluginCall) {
        val mode = call.getString("mode") ?: "playback"
        val audio = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        audio?.mode = if (mode == "record") AudioManager.MODE_IN_COMMUNICATION else AudioManager.MODE_NORMAL
        call.resolve()
    }

    @PluginMethod
    fun getDeviceInfo(call: PluginCall) {
        val pkgInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.packageManager.getPackageInfo(context.packageName, PackageManager.PackageInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            context.packageManager.getPackageInfo(context.packageName, 0)
        }
        val buildNumber = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            pkgInfo.longVersionCode.toString()
        } else {
            @Suppress("DEPRECATION")
            pkgInfo.versionCode.toString()
        }
        call.resolve(
            JSObject().apply {
                put("platform", "android")
                put("appVersion", pkgInfo.versionName ?: "1.0")
                put("buildNumber", buildNumber)
                put("osVersion", Build.VERSION.RELEASE ?: "")
            },
        )
    }

    @PluginMethod
    fun configureComposer(call: PluginCall) {
        val config = NativeComposerConfig(
            visible = call.getBoolean("visible") ?: false,
            chatId = call.getString("chatId"),
            text = call.getString("text"),
            placeholder = call.getString("placeholder") ?: "消息",
            mode = call.getString("mode") ?: "none",
            barTitle = call.getString("barTitle") ?: "",
            barBody = call.getString("barBody") ?: "",
            canSend = call.getBoolean("canSend") ?: true,
            canEdit = call.getBoolean("canEdit") ?: true,
            overLimit = call.getBoolean("overLimit") ?: false,
            charCounter = call.getString("charCounter") ?: "",
            emojiOpen = call.getBoolean("emojiOpen") ?: false,
            attachEnabled = call.getBoolean("attachEnabled") ?: true,
            theme = NativeComposerTheme.parse(call.getObject("theme")),
        )
        activity.runOnUiThread {
            (activity as? MainActivity)?.configureComposer(config)
            call.resolve()
        }
    }

    @PluginMethod
    fun setComposerText(call: PluginCall) {
        val text = call.getString("text") ?: ""
        val selectionStart = call.getInt("selectionStart")
        val selectionEnd = call.getInt("selectionEnd")
        activity.runOnUiThread {
            (activity as? MainActivity)?.setComposerText(text, selectionStart, selectionEnd)
            call.resolve()
        }
    }

    @PluginMethod
    fun focusComposer(call: PluginCall) {
        activity.runOnUiThread {
            (activity as? MainActivity)?.focusComposer()
            call.resolve()
        }
    }

    @PluginMethod
    fun blurComposer(call: PluginCall) {
        activity.runOnUiThread {
            (activity as? MainActivity)?.blurComposer()
            call.resolve()
        }
    }

    fun emitComposerTextChange(text: String, selectionStart: Int, selectionEnd: Int) {
        notifyListeners(
            "composerTextChange",
            JSObject().apply {
                put("text", text)
                put("selectionStart", selectionStart)
                put("selectionEnd", selectionEnd)
            },
        )
    }

    fun emitComposerSend(text: String) {
        notifyListeners("composerSend", JSObject().put("text", text))
    }

    fun emitComposerAction(action: String) {
        notifyListeners("composerAction", JSObject().put("action", action))
    }

    fun emitComposerHeightChange(heightDp: Int, keyboardHeightDp: Int, keyboardOpen: Boolean) {
        notifyListeners(
            "composerHeightChange",
            JSObject().apply {
                put("height", heightDp)
                put("keyboardHeight", keyboardHeightDp)
                put("keyboardOpen", keyboardOpen)
            },
        )
    }
}
