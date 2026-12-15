package com.shinoda.chat.core.network

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import com.shinoda.chat.core.models.ChatMessage
import com.shinoda.chat.core.models.EchoJson
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import java.util.concurrent.TimeUnit
import kotlin.math.max
import kotlin.math.roundToInt

@Serializable
private data class DirectUploadPartTarget(
    @SerialName("part_number") val partNumber: Int,
    val offset: Long,
    @SerialName("size_bytes") val sizeBytes: Long,
    val url: String,
)

@Serializable
private data class DirectUploadMultipart(
    @SerialName("oss_upload_id") val ossUploadId: String,
    val parts: List<DirectUploadPartTarget> = emptyList(),
)

@Serializable
private data class DirectUploadTarget(
    val mode: String = "single",
    val url: String? = null,
    val headers: Map<String, String>? = null,
    val multipart: DirectUploadMultipart? = null,
)

@Serializable
private data class CreateUploadSessionResponse(
    @SerialName("upload_id") val uploadId: String,
    @SerialName("received_bytes") val receivedBytes: Long = 0L,
    val deduplicated: Boolean? = null,
    @SerialName("direct_upload") val directUpload: DirectUploadTarget? = null,
)

/**
 * Uploads photos & arbitrary files via SHA-256 deduplication + Aliyun OSS V4 presigned PUT/multipart
 * direct upload (with automatic server chunked fallback) and 1600px JPEG photo compression.
 */
class AttachmentUploader(private val api: ApiClient) {
    private val ossClient = OkHttpClient.Builder()
        .connectTimeout(25, TimeUnit.SECONDS)
        .writeTimeout(180, TimeUnit.SECONDS)
        .readTimeout(180, TimeUnit.SECONDS)
        .build()

    suspend fun upload(
        token: String,
        chatId: String,
        rawBytes: ByteArray,
        fileName: String,
        mimeType: String,
        caption: String = "",
        replyTo: String? = null,
        compressPhoto: Boolean = true,
        onProgress: (Float) -> Unit = {},
    ): ChatMessage = withContext(Dispatchers.IO) {
        onProgress(0.05f)
        val (data, finalName, finalMime) = if (
            compressPhoto &&
            mimeType.startsWith("image/", ignoreCase = true) &&
            !mimeType.equals("image/gif", ignoreCase = true)
        ) {
            compressImageBytes(rawBytes)?.let { compressed ->
                Triple(compressed, replaceExtensionWithJpg(fileName), "image/jpeg")
            } ?: Triple(rawBytes, fileName, mimeType)
        } else {
            Triple(rawBytes, fileName, mimeType)
        }

        val hash = sha256Hex(data)

        @Serializable data class CreatePayload(
            @SerialName("file_name") val fileName: String,
            @SerialName("mime_type") val mimeType: String,
            @SerialName("size_bytes") val sizeBytes: Long,
            val fingerprint: String,
            @SerialName("content_hash") val contentHash: String,
        )

        val session: CreateUploadSessionResponse = api.json(
            "POST",
            "/api/chats/$chatId/attachments/uploads",
            token = token,
            bodyJson = EchoJson.encodeToString(
                CreatePayload(
                    fileName = finalName,
                    mimeType = finalMime,
                    sizeBytes = data.size.toLong(),
                    fingerprint = "$finalName:${data.size}:${System.currentTimeMillis() / 1000}",
                    contentHash = hash,
                ),
            ),
        )

        @Serializable data class CompletedPart(
            @SerialName("part_number") val partNumber: Int,
            val etag: String,
        )

        var completedOssUploadId: String? = null
        var completedParts: List<CompletedPart>? = null

        val direct = session.directUpload
        when {
            session.deduplicated == true -> onProgress(0.95f)
            direct != null && direct.mode == "multipart" && !direct.multipart?.parts.isNullOrEmpty() -> {
                val mp = direct.multipart!!
                val etags = mutableListOf<CompletedPart>()
                mp.parts.forEachIndexed { idx, part ->
                    val start = part.offset.toInt()
                    val end = minOf(data.size, start + part.sizeBytes.toInt())
                    val slice = data.copyOfRange(start, end)
                    val etag = putToOss(part.url, slice, direct.headers.orEmpty())
                    etags.add(CompletedPart(part.partNumber, etag))
                    onProgress(0.1f + 0.84f * (idx + 1).toFloat() / mp.parts.size.toFloat())
                }
                completedOssUploadId = mp.ossUploadId
                completedParts = etags
            }
            direct != null && !direct.url.isNullOrBlank() -> {
                putToOss(direct.url, data, direct.headers.orEmpty())
                onProgress(0.94f)
            }
            else -> uploadChunks(token, session.uploadId, data, session.receivedBytes, onProgress)
        }

        @Serializable data class CompletePayload(
            val content: String,
            @SerialName("is_sensitive") val isSensitive: Boolean = false,
            @SerialName("reply_to") val replyTo: String? = null,
            @SerialName("oss_upload_id") val ossUploadId: String? = null,
            val parts: List<CompletedPart>? = null,
        )

        val message: ChatMessage = api.json(
            "POST",
            "/api/attachments/uploads/${session.uploadId}/complete",
            token = token,
            bodyJson = EchoJson.encodeToString(
                CompletePayload(
                    content = caption,
                    replyTo = replyTo?.takeIf { it.isNotBlank() },
                    ossUploadId = completedOssUploadId,
                    parts = completedParts,
                ),
            ),
        )
        onProgress(1.0f)
        message
    }

    private fun putToOss(url: String, data: ByteArray, headers: Map<String, String>): String {
        val contentType = headers.entries.firstOrNull { it.key.equals("Content-Type", ignoreCase = true) }?.value
            ?: "application/octet-stream"
        val reqBuilder = Request.Builder()
            .url(url)
            .put(data.toRequestBody(contentType.toMediaType()))
        for ((k, v) in headers) {
            if (!k.equals("Content-Type", ignoreCase = true)) {
                reqBuilder.header(k, v)
            }
        }
        ossClient.newCall(reqBuilder.build()).execute().use { resp ->
            if (resp.code !in 200..299) {
                throw ApiException.HttpStatus(resp.code, "直传 OSS 失败 (${resp.code})")
            }
            return resp.header("ETag").orEmpty()
        }
    }

    private suspend fun uploadChunks(
        token: String,
        uploadId: String,
        data: ByteArray,
        startOffset: Long,
        onProgress: (Float) -> Unit,
    ) {
        val chunkSize = 1024 * 1024
        var offset = startOffset.toInt().coerceAtLeast(0)
        while (offset < data.size) {
            val end = minOf(offset + chunkSize, data.size)
            val chunk = data.copyOfRange(offset, end)
            api.requestBytes(
                method = "PUT",
                path = "/api/attachments/uploads/$uploadId/chunks",
                token = token,
                query = listOf("offset" to offset.toString()),
                bodyBytes = chunk,
                contentType = "application/octet-stream",
            )
            offset = end
            onProgress(0.1f + 0.84f * offset.toFloat() / max(1, data.size).toFloat())
        }
    }

    companion object {
        fun sha256Hex(data: ByteArray): String {
            val digest = MessageDigest.getInstance("SHA-256").digest(data)
            return digest.joinToString("") { "%02x".format(it) }
        }

        private fun compressImageBytes(raw: ByteArray, maxEdge: Int = 1600, quality: Int = 82): ByteArray? {
            val bitmap = BitmapFactory.decodeByteArray(raw, 0, raw.size) ?: return null
            val longest = max(bitmap.width, bitmap.height)
            val scaled = if (longest > maxEdge && longest > 0) {
                val ratio = maxEdge.toFloat() / longest.toFloat()
                val w = (bitmap.width * ratio).roundToInt().coerceAtLeast(1)
                val h = (bitmap.height * ratio).roundToInt().coerceAtLeast(1)
                Bitmap.createScaledBitmap(bitmap, w, h, true).also {
                    if (it !== bitmap) bitmap.recycle()
                }
            } else {
                bitmap
            }
            val out = ByteArrayOutputStream()
            scaled.compress(Bitmap.CompressFormat.JPEG, quality, out)
            scaled.recycle()
            return out.toByteArray()
        }

        private fun replaceExtensionWithJpg(name: String): String {
            val base = name.substringBeforeLast('.', name)
            return "$base.jpg"
        }
    }
}
