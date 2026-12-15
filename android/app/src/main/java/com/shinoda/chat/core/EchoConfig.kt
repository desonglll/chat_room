package com.shinoda.chat.core

import android.content.Context

object EchoConfig {
    const val DEFAULT_ORIGIN = "https://chat.sd-machine.online"
    private const val PREFS = "echo_config"
    private const val KEY_ORIGIN = "server_origin"
    private const val KEY_THEME = "theme_mode" // "system" | "light" | "dark"
    private const val KEY_PUSH_DETAIL = "push_detail_level" // "full" | "sender_only" | "minimal"

    @Volatile
    var serverOrigin: String = DEFAULT_ORIGIN
        private set

    fun init(context: Context) {
        val prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val saved = prefs.getString(KEY_ORIGIN, null)?.trim()?.trimEnd('/')
        serverOrigin = if (!saved.isNullOrBlank() && (saved.startsWith("https://") || saved.startsWith("http://"))) {
            saved
        } else {
            DEFAULT_ORIGIN
        }
    }

    fun setServerOrigin(context: Context, origin: String?) {
        val clean = origin?.trim()?.trimEnd('/')
        val valid = if (!clean.isNullOrBlank() && (clean.startsWith("https://") || clean.startsWith("http://"))) {
            clean
        } else {
            DEFAULT_ORIGIN
        }
        serverOrigin = valid
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_ORIGIN, valid)
            .apply()
    }

    fun getThemeMode(context: Context): String {
        return context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY_THEME, "system") ?: "system"
    }

    fun setThemeMode(context: Context, mode: String) {
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_THEME, mode)
            .apply()
    }

    fun getPushDetailLevel(context: Context): String {
        return context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(KEY_PUSH_DETAIL, "full") ?: "full"
    }

    fun setPushDetailLevel(context: Context, level: String) {
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_PUSH_DETAIL, level)
            .apply()
    }

    fun resolveUrl(path: String): String {
        if (path.isBlank()) return ""
        if (path.startsWith("http://") || path.startsWith("https://")) return path
        val normalized = if (path.startsWith("/")) path else "/$path"
        return "$serverOrigin$normalized"
    }

    fun webSocketUrl(path: String): String {
        val wsOrigin = when {
            serverOrigin.startsWith("https://") -> "wss://" + serverOrigin.removePrefix("https://")
            serverOrigin.startsWith("http://") -> "ws://" + serverOrigin.removePrefix("http://")
            else -> "wss://chat.sd-machine.online"
        }
        val normalized = if (path.startsWith("/")) path else "/$path"
        return "$wsOrigin$normalized"
    }
}
