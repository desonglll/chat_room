package com.shinoda.chat.push

import android.content.Context

data class BackgroundPushConfig(
    val enabled: Boolean,
    val apiBaseUrl: String,
    val authToken: String,
    val userId: String,
    val detailLevel: String,
    val activeChatId: String,
)

object BackgroundPushPrefs {
    private const val PREFS_NAME = "echo_bg_push_prefs"
    private const val KEY_ENABLED = "enabled"
    private const val KEY_BASE_URL = "api_base_url"
    private const val KEY_TOKEN = "auth_token"
    private const val KEY_USER_ID = "user_id"
    private const val KEY_DETAIL = "detail_level"
    private const val KEY_ACTIVE_CHAT = "active_chat_id"
    private const val KEY_FCM_TOKEN = "fcm_token"

    fun save(context: Context, config: BackgroundPushConfig) {
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_ENABLED, config.enabled)
            .putString(KEY_BASE_URL, config.apiBaseUrl)
            .putString(KEY_TOKEN, config.authToken)
            .putString(KEY_USER_ID, config.userId)
            .putString(KEY_DETAIL, config.detailLevel)
            .putString(KEY_ACTIVE_CHAT, config.activeChatId)
            .apply()
    }

    fun updateActiveChat(context: Context, chatId: String) {
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_ACTIVE_CHAT, chatId)
            .apply()
    }

    fun saveFcmToken(context: Context, token: String) {
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_FCM_TOKEN, token)
            .apply()
    }

    fun getFcmToken(context: Context): String? =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(KEY_FCM_TOKEN, null)

    fun load(context: Context): BackgroundPushConfig {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return BackgroundPushConfig(
            enabled = prefs.getBoolean(KEY_ENABLED, true),
            apiBaseUrl = prefs.getString(KEY_BASE_URL, "") ?: "",
            authToken = prefs.getString(KEY_TOKEN, "") ?: "",
            userId = prefs.getString(KEY_USER_ID, "") ?: "",
            detailLevel = prefs.getString(KEY_DETAIL, "full") ?: "full",
            activeChatId = prefs.getString(KEY_ACTIVE_CHAT, "") ?: "",
        )
    }

    fun shouldRun(context: Context): Boolean {
        val cfg = load(context)
        return cfg.enabled && cfg.authToken.isNotBlank() && cfg.apiBaseUrl.isNotBlank()
    }
}
