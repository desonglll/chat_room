package com.shinoda.chat.core.network

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.os.Handler
import android.os.Looper
import com.shinoda.chat.core.EchoConfig
import com.shinoda.chat.core.models.AccountServerFrame
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject
import java.util.concurrent.TimeUnit
import kotlin.math.min
import kotlin.math.pow

class AccountSocket(private val context: Context) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val client = OkHttpClient.Builder()
        .pingInterval(20, TimeUnit.SECONDS)
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(0, TimeUnit.MILLISECONDS)
        .build()

    private var webSocket: WebSocket? = null
    private var token: String = ""
    private var stopped = true
    private var attempt = 0
    private var networkCallback: ConnectivityManager.NetworkCallback? = null

    var onFrame: ((AccountServerFrame) -> Unit)? = null

    private val reconnectRunnable = Runnable { if (!stopped) open() }

    fun connect(token: String) {
        if (token.isBlank()) return
        disconnect()
        this.token = token
        this.stopped = false
        this.attempt = 0
        registerNetworkCallback()
        open()
    }

    fun reconnectNow() {
        if (stopped || token.isBlank()) return
        mainHandler.removeCallbacks(reconnectRunnable)
        closeSocket()
        attempt = 0
        open()
    }

    fun disconnect() {
        stopped = true
        mainHandler.removeCallbacks(reconnectRunnable)
        unregisterNetworkCallback()
        closeSocket()
    }

    private fun open() {
        if (stopped || token.isBlank()) return
        closeSocket()
        val wsUrl = EchoConfig.webSocketUrl("/ws/account")
        val req = Request.Builder().url(wsUrl).build()
        val authToken = token
        webSocket = client.newWebSocket(
            req,
            object : WebSocketListener() {
                override fun onOpen(ws: WebSocket, response: Response) {
                    attempt = 0
                    ws.send(JSONObject().put("token", authToken).toString())
                }

                override fun onMessage(ws: WebSocket, text: String) {
                    val frame = AccountServerFrame.decode(text) ?: return
                    mainHandler.post { onFrame?.invoke(frame) }
                }

                override fun onClosing(ws: WebSocket, code: Int, reason: String) {
                    ws.close(1000, null)
                }

                override fun onClosed(ws: WebSocket, code: Int, reason: String) {
                    if (webSocket === ws && !stopped) {
                        webSocket = null
                        scheduleReconnect()
                    }
                }

                override fun onFailure(ws: WebSocket, t: Throwable, response: Response?) {
                    if (webSocket === ws && !stopped) {
                        webSocket = null
                        scheduleReconnect()
                    }
                }
            },
        )
    }

    private fun scheduleReconnect() {
        if (stopped) return
        val delayMs = (min(12.0, 1.0 * 1.6.pow(attempt.toDouble())) * 1000).toLong()
        attempt += 1
        mainHandler.removeCallbacks(reconnectRunnable)
        mainHandler.postDelayed(reconnectRunnable, delayMs)
    }

    private fun closeSocket() {
        webSocket?.close(1000, "disconnect")
        webSocket = null
    }

    private fun registerNetworkCallback() {
        val cm = context.applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                mainHandler.post {
                    if (!stopped && webSocket == null) {
                        reconnectNow()
                    }
                }
            }
        }
        networkCallback = cb
        runCatching { cm.registerDefaultNetworkCallback(cb) }.onFailure { networkCallback = null }
    }

    private fun unregisterNetworkCallback() {
        val cb = networkCallback ?: return
        networkCallback = null
        val cm = context.applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        runCatching { cm.unregisterNetworkCallback(cb) }
    }
}
