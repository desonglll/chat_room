package online.sdmachine.chat

import android.Manifest
import android.content.pm.PackageManager
import android.os.Bundle
import android.view.View
import android.webkit.PermissionRequest
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import com.getcapacitor.BridgeActivity
import com.getcapacitor.BridgeWebChromeClient
import online.sdmachine.chat.plugins.EchoNativePlugin
import online.sdmachine.chat.plugins.NotificationHelper

class MainActivity : BridgeActivity() {
    private var pendingWebPermission: PermissionRequest? = null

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
