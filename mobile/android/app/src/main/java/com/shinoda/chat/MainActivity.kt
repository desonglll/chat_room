package com.shinoda.chat

import android.Manifest
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Color
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.webkit.PermissionRequest
import android.widget.FrameLayout
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsAnimationCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.isVisible
import androidx.core.view.updateLayoutParams
import com.getcapacitor.BridgeActivity
import com.getcapacitor.BridgeWebChromeClient
import com.shinoda.chat.plugins.EchoNativeComposerView
import com.shinoda.chat.plugins.EchoNativePlugin
import com.shinoda.chat.plugins.NativeComposerConfig
import com.shinoda.chat.plugins.NotificationHelper

class MainActivity : BridgeActivity() {
    private var pendingWebPermission: PermissionRequest? = null
    private var rootContainer: FrameLayout? = null
    private var composerView: EchoNativeComposerView? = null
    private var lastImeBottomPx = 0
    private var lastNavBottomPx = 0
    private var isAnimatingIme = false
    private var animStartImePx = 0
    private var animTargetImePx = 0
    private var lastEmittedComposerDp = -1
    private var lastEmittedKeyboardDp = -1
    private var lastEmittedKeyboardOpen = false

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

    override fun onResume() {
        super.onResume()
        // Re-assert ownership of decorView's WindowInsetsAnimationCompat callback after
        // Capacitor's async KeyboardPlugin.load() which otherwise installs a DISPATCH_MODE_STOP no-op.
        rootContainer?.let { container ->
            installImeAnimationCallback(container)
            container.postDelayed({ installImeAnimationCallback(container) }, 160L)
        }
    }

    private fun nativePlugin(): EchoNativePlugin? =
        bridge?.getPlugin("EchoNative")?.instance as? EchoNativePlugin

    fun syncWindowTheme(bgHex: String, isDark: Boolean) {
        val color = try {
            Color.parseColor(bgHex)
        } catch (_: Exception) {
            if (isDark) Color.parseColor("#181818") else Color.WHITE
        }
        window.decorView.setBackgroundColor(color)
        rootContainer?.setBackgroundColor(color)
        bridge?.webView?.setBackgroundColor(color)
    }

    fun configureComposer(config: NativeComposerConfig) {
        val composer = composerView ?: return
        config.theme?.let {
            rootContainer?.setBackgroundColor(it.bg)
            bridge?.webView?.setBackgroundColor(it.bg)
        }
        composer.applyConfig(config)
        val wasVisible = composer.isVisible
        if (!config.visible && wasVisible) {
            composer.blurInput()
        }
        composer.isVisible = config.visible
        if (!isAnimatingIme) {
            applySettledLayout(lastImeBottomPx, lastNavBottomPx)
        }
        emitMetrics(force = false)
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

    private fun isSystemNightMode(): Boolean {
        val mode = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
        return mode == Configuration.UI_MODE_NIGHT_YES
    }

    private fun installNativeComposerHost() {
        val webView = bridge?.webView ?: return
        val parent = webView.parent as? ViewGroup ?: return
        val index = parent.indexOfChild(webView)
        val originalParams = webView.layoutParams
        val initialBg = if (isSystemNightMode()) Color.parseColor("#181818") else Color.WHITE

        window.decorView.setBackgroundColor(initialBg)
        webView.setBackgroundColor(initialBg)

        val container = FrameLayout(this).apply {
            layoutParams = originalParams
            setBackgroundColor(initialBg)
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
                if (!isAnimatingIme) {
                    applySettledLayout(lastImeBottomPx, lastNavBottomPx)
                }
                emitMetrics(force = false)
            }
        }

        parent.removeView(webView)
        container.addView(
            webView,
            FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
        )
        container.addView(
            composer,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM,
            ),
        )
        parent.addView(container, index)

        rootContainer = container
        composerView = composer

        installInsetsListeners(container)
    }

    /**
     * 120fps RenderThread GPU `translationY` IME synchronizer (Telegram Android pattern):
     * - Zero per-frame WebView resize & zero per-frame JS bridge calls during keyboard animation
     * - WebView, native composer, and keyboard glide together 1:1 on every vsync frame
     */
    private fun installInsetsListeners(container: FrameLayout) {
        ViewCompat.setOnApplyWindowInsetsListener(container) { _, insets ->
            val imeBottom = insets.getInsets(WindowInsetsCompat.Type.ime()).bottom
            val navBottom = insets.getInsets(WindowInsetsCompat.Type.navigationBars()).bottom
            lastNavBottomPx = navBottom
            if (!isAnimatingIme) {
                lastImeBottomPx = imeBottom
                applySettledLayout(imeBottom, navBottom)
                emitMetrics(force = false)
            }
            insets
        }
        installImeAnimationCallback(container)
        // Re-assert after Capacitor's async plugin init completes so KeyboardPlugin cannot clobber us.
        container.postDelayed({ installImeAnimationCallback(container) }, 160L)
        ViewCompat.requestApplyInsets(container)
    }

    private fun installImeAnimationCallback(container: FrameLayout) {
        val decorView = window.decorView
        ViewCompat.setWindowInsetsAnimationCallback(
            decorView,
            object : WindowInsetsAnimationCompat.Callback(DISPATCH_MODE_CONTINUE_ON_SUBTREE) {
                override fun onPrepare(animation: WindowInsetsAnimationCompat) {
                    if ((animation.typeMask and WindowInsetsCompat.Type.ime()) == 0) return
                    isAnimatingIme = true
                    animStartImePx = lastImeBottomPx
                }

                override fun onStart(
                    animation: WindowInsetsAnimationCompat,
                    bounds: WindowInsetsAnimationCompat.BoundsCompat,
                ): WindowInsetsAnimationCompat.BoundsCompat {
                    if ((animation.typeMask and WindowInsetsCompat.Type.ime()) == 0) return bounds
                    val rootInsets = ViewCompat.getRootWindowInsets(decorView)
                    val targetIme = rootInsets?.getInsets(WindowInsetsCompat.Type.ime())?.bottom
                        ?: if (animStartImePx == 0) bounds.upperBound.bottom else 0
                    animTargetImePx = targetIme
                    lastImeBottomPx = targetIme

                    val composer = composerView
                    val webView = bridge?.webView
                    val opening = animTargetImePx > animStartImePx
                    val composerH = if (composer != null && composer.isVisible) composer.height else 0

                    if (opening) {
                        composer?.setBottomNavigationInset(0)
                        composer?.updateLayoutParams<FrameLayout.LayoutParams> {
                            bottomMargin = animTargetImePx
                        }
                        composer?.translationY = (animTargetImePx - animStartImePx).toFloat()
                        webView?.translationY = 0f
                    } else {
                        // Closing: expand WebView once at start so messages are already painted behind
                        // the descending keyboard, then glide WebView & composer down together on GPU.
                        webView?.updateLayoutParams<FrameLayout.LayoutParams> {
                            bottomMargin = composerH
                        }
                        webView?.translationY = -animStartImePx.toFloat()
                        composer?.translationY = 0f
                    }
                    emitMetrics(force = false, overrideImePx = animTargetImePx)
                    return bounds
                }

                override fun onProgress(
                    insets: WindowInsetsCompat,
                    runningAnimations: MutableList<WindowInsetsAnimationCompat>,
                ): WindowInsetsCompat {
                    val hasIme = runningAnimations.any {
                        (it.typeMask and WindowInsetsCompat.Type.ime()) != 0
                    }
                    if (!hasIme) return insets
                    val currentImePx = insets.getInsets(WindowInsetsCompat.Type.ime()).bottom
                    val baseBottom = maxOf(animTargetImePx, animStartImePx)
                    composerView?.translationY = (baseBottom - currentImePx).coerceAtLeast(0).toFloat()
                    bridge?.webView?.translationY = -currentImePx.toFloat()
                    return insets
                }

                override fun onEnd(animation: WindowInsetsAnimationCompat) {
                    if ((animation.typeMask and WindowInsetsCompat.Type.ime()) == 0) return
                    isAnimatingIme = false
                    val rootInsets = ViewCompat.getRootWindowInsets(decorView)
                    val imeBottom = rootInsets?.getInsets(WindowInsetsCompat.Type.ime())?.bottom ?: animTargetImePx
                    val navBottom = rootInsets?.getInsets(WindowInsetsCompat.Type.navigationBars())?.bottom ?: lastNavBottomPx
                    lastImeBottomPx = imeBottom
                    lastNavBottomPx = navBottom
                    composerView?.translationY = 0f
                    bridge?.webView?.translationY = 0f
                    applySettledLayout(imeBottom, navBottom)
                    emitMetrics(force = false)
                }
            },
        )
    }

    private fun applySettledLayout(imeBottomPx: Int, navBottomPx: Int) {
        val composer = composerView
        val webView = bridge?.webView ?: return
        val composerVisible = composer != null && composer.isVisible
        composer?.setBottomNavigationInset((navBottomPx - imeBottomPx).coerceAtLeast(0))
        composer?.updateLayoutParams<FrameLayout.LayoutParams> {
            if (bottomMargin != imeBottomPx) bottomMargin = imeBottomPx
        }
        val composerH = if (composerVisible) composer?.height ?: 0 else 0
        val desiredWebBottom = imeBottomPx + composerH
        webView.updateLayoutParams<FrameLayout.LayoutParams> {
            if (bottomMargin != desiredWebBottom) bottomMargin = desiredWebBottom
        }
    }

    private fun emitMetrics(force: Boolean, overrideImePx: Int? = null) {
        val density = resources.displayMetrics.density.coerceAtLeast(1f)
        val composer = composerView
        val composerHeightDp = if (composer != null && composer.isVisible) {
            Math.round(composer.height / density)
        } else {
            0
        }
        val imePx = overrideImePx ?: lastImeBottomPx
        val keyboardHeightDp = Math.round(imePx / density)
        val keyboardOpen = imePx > 0
        if (!force &&
            composerHeightDp == lastEmittedComposerDp &&
            keyboardHeightDp == lastEmittedKeyboardDp &&
            keyboardOpen == lastEmittedKeyboardOpen
        ) {
            return
        }
        lastEmittedComposerDp = composerHeightDp
        lastEmittedKeyboardDp = keyboardHeightDp
        lastEmittedKeyboardOpen = keyboardOpen
        nativePlugin()?.emitComposerHeightChange(
            heightDp = composerHeightDp,
            keyboardHeightDp = keyboardHeightDp,
            keyboardOpen = keyboardOpen,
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
