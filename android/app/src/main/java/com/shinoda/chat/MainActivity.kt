package com.shinoda.chat

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.core.content.ContextCompat
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import com.shinoda.chat.app.AppState
import com.shinoda.chat.features.main.EchoAppRoot
import com.shinoda.chat.ui.theme.EchoTheme

class MainActivity : ComponentActivity() {
    private lateinit var appState: AppState

    private val notificationPermissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { /* Permission granted or denied; service starts cleanly either way. */ }

    override fun onCreate(savedInstanceState: Bundle?) {
        val splash = installSplashScreen()
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()

        appState = AppState(applicationContext)
        splash.setKeepOnScreenCondition { appState.isHydrating.value }

        requestNotificationPermissionIfNeeded()
        handleIntentDeepLink(intent)

        setContent {
            val themeMode by appState.themeMode.collectAsState()
            EchoTheme(themeMode = themeMode) {
                EchoAppRoot(appState = appState)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntentDeepLink(intent)
    }

    private fun handleIntentDeepLink(intent: Intent?) {
        if (intent == null) return
        val extraRoute = intent.getStringExtra("echo_route_url")
        if (!extraRoute.isNullOrBlank()) {
            appState.handleDeepLink(extraRoute)
            return
        }
        val uri = intent.data ?: return
        val path = when (uri.scheme) {
            "echochat" -> "/" + listOfNotNull(uri.host, uri.path?.trimStart('/'))
                .filter { it.isNotBlank() }
                .joinToString("/")
            else -> uri.path
        }
        appState.handleDeepLink(path)
    }

    private fun requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val granted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.POST_NOTIFICATIONS,
        ) == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            notificationPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }
}
