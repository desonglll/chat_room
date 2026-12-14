package com.shinoda.chat

import android.Manifest
import android.content.pm.PackageManager
import android.os.Bundle
import android.view.View
import android.view.ViewGroup
import android.webkit.PermissionRequest
import android.widget.LinearLayout
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsAnimationCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.isVisible
import com.getcapacitor.BridgeActivity
import com.getcapacitor.BridgeWebChromeClient
import com.shinoda.chat.plugins.EchoNativeComposerView
import com.shinoda.chat.plugins.EchoNativePlugin
import com.shinoda.chat.plugins.NativeComposerConfig
import com.shinoda.chat.plugins.NotificationHelper

class MainActivity : BridgeActivity() {
    private var pendingWebPermission: PermissionRequest? = null
    private var rootContainer: LinearLayout? = null
    private var composerView: EchoNativeComposerView? = null
    private var lastImeBottomPx = 0
    private var lastNavBottomPx = 0

    private val mediaPermissionLauncher =
        registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { results ->
            val request = pendingWebPermission
            pendingWebPermission = null
            if (request == null) return@registerForActivityResult
            val allGranted = results.values.all { it }
            if (allGranted) {
                request.grant(request.resources)
            } else {
                request.deny()
            }
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        registerPlugin(EchoNativePlugin::class.java)
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        NotificationHelper.ensureChannels(this)
        configureWebView()
        installNativeComposerHost()
    }

    private fun nativePlugin(): EchoNativePlugin? =
        bridge?.getPlugin("EchoNative")?.instance as? EchoNativePlugin

    fun configureComposer(config: NativeComposerConfig) {
        val composer = composerView ?: return
        config.theme?.let { rootContainer?.setBackgroundColor(it.bg) }
        composer.applyConfig(config)
        val wasVisible = composer.isVisible
        if (!config.visible && wasVisible) {
            composer.blurInput()
        }
        composer.isVisible = config.visible
        applyInsets(lastImeBottomPx, lastNavBottomPx)
    }

    fun setComposerText(text: String, selectionStart: Int?, selectionEnd: Int?) {
        composerView?.setText(text, selectionStart, selectionEnd)
    }

    fun focusComposer() {
        val composer = composerView ?: return
        if (composer.isVisible) composer.focusInput()
    }

    fun blurComposer() {
        composerView?.blurInput()
    }

    private fun installNativeComposerHost() {
        val webView = bridge?.webView ?: return
        val parent = webView.parent as? ViewGroup ?: return
        val index = parent.indexOfChild(webView)
        val originalParams = webView.layoutParams

        val container = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = originalParams
        }
        val composer = EchoNativeComposerView(this).apply {
            isVisible = false
            onTextChange = { text, start, end ->
                nativePlugin()?.emitComposerTextChange(text, start, end)
            }
            onSend = { text ->
                nativePlugin()?.emitComposerSend(text)
            }
            onAction = { action ->
                nativePlugin()?.emitComposerAction(action)
            }
            onHeightChange = {
                emitMetrics()
            }
        }

        parent.removeView(webView)
        container.addView(
            webView,
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f),
        )
        container.addView(
            composer,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )
        parent.addView(container, index)

        rootContainer = container
        composerView = composer

        installImeInsetsSynchronizer(container)
    }

    /**
     * Frame-synchronized IME animation (Telegram Android pattern):
     * - Tracks `WindowInsetsCompat.Type.ime()` on every frame of `WindowInsetsAnimationCompat`
     * - Smoothly collapses composer bottom navigation-bar padding as the IME rises
     * - Resizes WebView above both the native composer (in chats) and the IME (on Login/Settings/Modals)
     */
    private fun installImeInsetsSynchronizer(container: View) {
        val decorView = window.decorView
        ViewCompat.setOnApplyWindowInsetsListener(container) { _, insets ->
            val imeBottom = insets.getInsets(WindowInsetsCompat.Type.ime()).bottom
            val navBottom = insets.getInsets(WindowInsetsCompat.Type.navigationBars()).bottom
            applyInsets(imeBottom, navBottom)
            insets
        }
        ViewCompat.setWindowInsetsAnimationCallback(
            decorView,
            object : WindowInsetsAnimationCompat.Callback(DISPATCH_MODE_CONTINUE_ON_SUBTREE) {
                override fun onProgress(
                    insets: WindowInsetsCompat,
                    runningAnimations: MutableList<WindowInsetsAnimationCompat>,
                ): WindowInsetsCompat {
                    val imeBottom = insets.getInsets(WindowInsetsCompat.Type.ime()).bottom
                    val navBottom = insets.getInsets(WindowInsetsCompat.Type.navigationBars()).bottom
                    applyInsets(imeBottom, navBottom)
                    return insets
                }

                override fun onEnd(animation: WindowInsetsAnimationCompat) {
                    val rootInsets = ViewCompat.getRootWindowInsets(decorView) ?: return
                    val imeBottom = rootInsets.getInsets(WindowInsetsCompat.Type.ime()).bottom
                    val navBottom = rootInsets.getInsets(WindowInsetsCompat.Type.navigationBars()).bottom
                    applyInsets(imeBottom, navBottom)
                }
            },
        )
        ViewCompat.requestApplyInsets(container)
    }

    private fun applyInsets(imeBottomPx: Int, navBottomPx: Int) {
        lastImeBottomPx = imeBottomPx
        lastNavBottomPx = navBottomPx
        val container = rootContainer ?: return
        val composer = composerView
        container.setPadding(0, 0, 0, imeBottomPx)
        composer?.setBottomNavigationInset((navBottomPx - imeBottomPx).coerceAtLeast(0))
        emitMetrics()
    }

    private fun emitMetrics() {
        val density = resources.displayMetrics.density.coerceAtLeast(1f)
        val composer = composerView
        val composerHeightDp = if (composer != null && composer.isVisible) {
            Math.round(composer.height / density)
        } else {
            0
        }
        val keyboardHeightDp = Math.round(lastImeBottomPx / density)
        nativePlugin()?.emitComposerHeightChange(
            heightDp = composerHeightDp,
            keyboardHeightDp = keyboardHeightDp,
            keyboardOpen = lastImeBottomPx > 0,
        )
    }

    private fun configureWebView() {
        val webView = bridge?.webView ?: return
        webView.overScrollMode = View.OVER_SCROLL_NEVER
        webView.settings.mediaPlaybackRequiresUserGesture = false
        webView.webChromeClient = object : BridgeWebChromeClient(bridge) {
            override fun onPermissionRequest(request: PermissionRequest) {
                runOnUiThread { handleWebMediaPermission(request) }
            }
        }
    }

    private fun handleWebMediaPermission(request: PermissionRequest) {
        val needed = mutableListOf<String>()
        for (resource in request.resources) {
            when (resource) {
                PermissionRequest.RESOURCE_AUDIO_CAPTURE -> needed += Manifest.permission.RECORD_AUDIO
                PermissionRequest.RESOURCE_VIDEO_CAPTURE -> needed += Manifest.permission.CAMERA
            }
        }
        val missing = needed.filter {
            ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED
        }
        if (missing.isEmpty()) {
            request.grant(request.resources)
        } else {
            pendingWebPermission?.deny()
            pendingWebPermission = request
            mediaPermissionLauncher.launch(missing.toTypedArray())
        }
    }
}
