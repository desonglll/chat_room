package com.shinoda.chat.core

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.os.Build
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID

data class RecordedVoice(
    val bytes: ByteArray,
    val fileName: String,
    val durationMs: Int,
    val waveform: List<Int>,
)

data class VoicePlaybackState(
    val messageId: String? = null,
    val isPlaying: Boolean = false,
    val progress: Float = 0f,
    val positionMs: Int = 0,
    val durationMs: Int = 0,
)

class VoiceManager(private val context: Context) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private var recorder: MediaRecorder? = null
    private var recordFile: File? = null
    private var recordStartedAtMs: Long = 0L
    private val samples = mutableListOf<Int>()
    private var meterJob: Job? = null

    private var player: MediaPlayer? = null
    private var progressJob: Job? = null

    private val _isRecording = MutableStateFlow(false)
    val isRecording: StateFlow<Boolean> = _isRecording.asStateFlow()

    private val _recordingElapsedMs = MutableStateFlow(0)
    val recordingElapsedMs: StateFlow<Int> = _recordingElapsedMs.asStateFlow()

    private val _playback = MutableStateFlow(VoicePlaybackState())
    val playback: StateFlow<VoicePlaybackState> = _playback.asStateFlow()

    fun startRecording(): Boolean {
        stopPlayback()
        cancelRecording()
        val outDir = File(context.cacheDir, "echo-voice").apply { mkdirs() }
        val file = File(outDir, "voice-${UUID.randomUUID()}.m4a")
        return try {
            val mr = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                MediaRecorder(context)
            } else {
                @Suppress("DEPRECATION")
                MediaRecorder()
            }
            mr.setAudioSource(MediaRecorder.AudioSource.MIC)
            mr.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            mr.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            mr.setAudioEncodingBitRate(64_000)
            mr.setAudioSamplingRate(32_000)
            mr.setOutputFile(file.absolutePath)
            mr.prepare()
            mr.start()

            recorder = mr
            recordFile = file
            recordStartedAtMs = System.currentTimeMillis()
            samples.clear()
            _recordingElapsedMs.value = 0
            _isRecording.value = true

            meterJob = scope.launch {
                while (isActive && _isRecording.value) {
                    val elapsed = (System.currentTimeMillis() - recordStartedAtMs).toInt()
                    _recordingElapsedMs.value = elapsed
                    val amp = runCatching { recorder?.maxAmplitude ?: 0 }.getOrDefault(0)
                    val normalized = ((amp / 32767.0) * 31.0).toInt().coerceIn(2, 31)
                    if (samples.size < 64) {
                        samples.add(normalized)
                    } else {
                        samples[samples.lastIndex] = normalized
                    }
                    delay(80)
                }
            }
            true
        } catch (_: Exception) {
            cancelRecording()
            false
        }
    }

    fun stopRecording(): RecordedVoice? {
        if (!_isRecording.value) return null
        meterJob?.cancel()
        meterJob = null
        val duration = (System.currentTimeMillis() - recordStartedAtMs).toInt().coerceAtLeast(300)
        val file = recordFile
        val mr = recorder
        recorder = null
        recordFile = null
        _isRecording.value = false
        _recordingElapsedMs.value = 0
        return try {
            mr?.stop()
            mr?.release()
            if (file == null || !file.exists() || duration < 450) {
                file?.delete()
                null
            } else {
                val bytes = file.readBytes()
                file.delete()
                val wave = if (samples.isEmpty()) List(20) { 10 } else samples.take(36)
                RecordedVoice(
                    bytes = bytes,
                    fileName = "voice-${System.currentTimeMillis()}.m4a",
                    durationMs = duration,
                    waveform = wave,
                )
            }
        } catch (_: Exception) {
            runCatching { mr?.release() }
            file?.delete()
            null
        }
    }

    fun cancelRecording() {
        meterJob?.cancel()
        meterJob = null
        runCatching { recorder?.stop() }
        runCatching { recorder?.release() }
        recorder = null
        recordFile?.delete()
        recordFile = null
        _isRecording.value = false
        _recordingElapsedMs.value = 0
    }

    fun togglePlayback(messageId: String, url: String, authToken: String?, onStarted: () -> Unit = {}) {
        val current = _playback.value
        if (current.messageId == messageId && player != null) {
            val p = player ?: return
            if (p.isPlaying) {
                p.pause()
                _playback.value = current.copy(isPlaying = false)
            } else {
                p.start()
                _playback.value = current.copy(isPlaying = true)
            }
            return
        }
        stopPlayback()
        scope.launch {
            val cached = withContext(Dispatchers.IO) {
                runCatching {
                    NativeMediaSaver.downloadToCache(context, url, "$messageId.m4a", authToken)
                }.getOrNull()
            } ?: return@launch

            try {
                val mp = MediaPlayer().apply {
                    setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                            .build(),
                    )
                    setDataSource(cached.absolutePath)
                    setOnCompletionListener {
                        stopPlayback()
                    }
                    prepare()
                    start()
                }
                player = mp
                onStarted()
                _playback.value = VoicePlaybackState(
                    messageId = messageId,
                    isPlaying = true,
                    progress = 0f,
                    positionMs = 0,
                    durationMs = mp.duration.coerceAtLeast(1),
                )
                progressJob = scope.launch {
                    while (isActive && player === mp) {
                        if (mp.isPlaying) {
                            val dur = mp.duration.coerceAtLeast(1)
                            val pos = mp.currentPosition.coerceIn(0, dur)
                            _playback.value = VoicePlaybackState(
                                messageId = messageId,
                                isPlaying = true,
                                progress = pos.toFloat() / dur.toFloat(),
                                positionMs = pos,
                                durationMs = dur,
                            )
                        }
                        delay(80)
                    }
                }
            } catch (_: Exception) {
                stopPlayback()
            }
        }
    }

    fun stopPlayback() {
        progressJob?.cancel()
        progressJob = null
        runCatching { player?.stop() }
        runCatching { player?.release() }
        player = null
        _playback.value = VoicePlaybackState()
    }
}
