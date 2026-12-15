package com.shinoda.chat.core.network

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.os.Handler
import android.os.Looper
import com.shinoda.chat.core.EchoConfig
import com.shinoda.chat.core.models.ChatServerFrame
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject
import java.util.concurrent.TimeUnit
import kotlin.math.min
import kotlin.math.pow

sealed interface SocketConnectionState {
    data object Idle : SocketConnectionState
    data object Connecting : SocketConnectionState
    data object Online : SocketConnectionState
    data object Reconnecting : SocketConnectionState
    data class Failed(val reason: String) : SocketConnectionState
}

class ChatSocket(private val context: Context) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val client = OkHttpClient.Builder()
        .pingInterval(18, TimeUnit.SECONDS)
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(0, TimeUnit.MILLISECONDS)
        .build()

    private var webSocket: WebSocket? = null
    private var roomId: String = ""
    private var token: String = ""
    private var stopped = true
    private var attempt = 0
    private var networkCallback: ConnectivityManager.NetworkCallback? = null

    var onFrame: ((ChatServerFrame) -> Unit)? = null
    var onStateChange: ((SocketConnectionState) -> Unit)? = null

    private val reconnectRunnable = Runnable { if (!stopped) open() }

    fun connect(roomId: String, token: String) {
        disconnect()
        this.roomId = roomId
        this.token = token
        this.stopped = false
        this.attempt = 0
        registerNetworkCallback()
        open()
    }

    fun reconnectNow() {
        if (stopped || roomId.isBlank() || token.isBlank()) return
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
        emitState(SocketConnectionState.Idle)
    }

    fun sendJson(payload: Map<String, Any?>): Boolean {
        val ws = webSocket ?: return false
        if (stopped) return false
        val json = JSONObject()
        for ((k, v) in payload) {
            if (v != null) json.put(k, v)
        }
        return ws.send(json.toString())
    }

    private fun open() {
        if (stopped || roomId.isBlank() || token.isBlank()) return
        closeSocket()
        emitState(if (attempt == 0) SocketConnectionState.Connecting else SocketConnectionState.Reconnecting)

        val wsUrl = EchoConfig.webSocketUrl("/ws/$roomId")
        val req = Request.Builder().url(wsUrl).build()
        val authToken = token

        webSocket = client.newWebSocket(
            req,
            object : WebSocketListener() {
                override fun onOpen(ws: WebSocket, response: Response) {
                    ws.send(JSONObject().put("type", "join").put("token", authToken).toString())
                }

                override fun onMessage(ws: WebSocket, text: String) {
                    val frame = ChatServerFrame.decode(text) ?: return
                    mainHandler.post {
                        if (webSocket !== ws || stopped) return@post
                        when (frame) {
                            is ChatServerFrame.AuthOK, ChatServerFrame.HistoryComplete -> {
                                attempt = 0
                                emitState(SocketConnectionState.Online)
                            }
                            is ChatServerFrame.AuthFail -> {
                                onFrame?.invoke(frame)
                                val lower = frame.reason.lowercase()
                                val permanent = lower.contains("locked") ||
                                    lower.contains("锁") ||
                                    lower.contains("membership required") ||
                                    lower.contains("membership pending") ||
                                    lower.contains("room not found") ||
                                    lower.contains("login required")
                                if (permanent) {
                                    stopped = true
                                    unregisterNetworkCallback()
                                    closeSocket()
                                    emitState(SocketConnectionState.Failed(frame.reason))
                                    return@post
                                }
                                emitState(SocketConnectionState.Reconnecting)
                                closeSocket()
                                scheduleReconnect()
                                return@post
                            }
                            else -> Unit
                        }
                        onFrame?.invoke(frame)
                    }
                }

                override fun onClosing(ws: WebSocket, code: Int, reason: String) {
                    ws.close(1000, null)
                }

                override fun onClosed(ws: WebSocket, code: Int, reason: String) {
                    mainHandler.post {
                        if (webSocket === ws && !stopped) {
                            webSocket = null
                            emitState(SocketConnectionState.Reconnecting)
                            scheduleReconnect()
                        }
                    }
                }

                override fun onFailure(ws: WebSocket, t: Throwable, response: Response?) {
                    mainHandler.post {
                        if (webSocket === ws && !stopped) {
                            webSocket = null
                            emitState(SocketConnectionState.Reconnecting)
                            scheduleReconnect()
                        }
                    }
                }
            },
        )
    }

    private fun scheduleReconnect() {
        if (stopped) return
        val delayMs = (min(8.0, 0.8 * 1.5.pow(attempt.toDouble())) * 1000).toLong()
        attempt += 1
        mainHandler.removeCallbacks(reconnectRunnable)
        mainHandler.postDelayed(reconnectRunnable, delayMs)
    }

    private fun closeSocket() {
        webSocket?.close(1000, "close")
        webSocket = null
    }

    private fun emitState(state: SocketConnectionState) {
        mainHandler.post { onStateChange?.invoke(state) }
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
