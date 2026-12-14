package online.sdmachine.chat.plugins

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.core.content.FileProvider
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID

/**
 * Streams remote chat attachments natively without buffering into WebView JS memory.
 * Supports Scoped Storage MediaStore gallery saves and FileProvider OS share sheets.
 */
object NativeMediaSaver {
    fun sanitizeFileName(raw: String?): String {
        val trimmed = raw?.trim().orEmpty()
        val base = trimmed.substringAfterLast('/').substringAfterLast('\\')
        return if (base.isEmpty()) "attachment" else base.replace(Regex("[\\r\\n]"), "_")
    }

    fun isVideo(fileName: String, mimeType: String?): Boolean {
        if (mimeType?.startsWith("video/", ignoreCase = true) == true) return true
        val ext = fileName.substringAfterLast('.', "").lowercase()
        return ext in setOf("mp4", "mov", "m4v", "webm", "mkv", "3gp")
    }

    fun downloadToCache(context: Context, urlString: String, fileName: String, authToken: String?): File {
        val connection = openFollowingRedirects(urlString, authToken, 0)
        try {
            val code = connection.responseCode
            if (code !in 200..299) {
                throw IOException("HTTP $code downloading attachment")
            }
            val dir = File(context.cacheDir, "echo-downloads").apply { mkdirs() }
            val safeName = sanitizeFileName(fileName)
            val dest = File(dir, "${UUID.randomUUID()}-$safeName")
            connection.inputStream.use { input ->
                FileOutputStream(dest).use { output ->
                    input.copyTo(output, bufferSize = 32 * 1024)
                }
            }
            return dest
        } finally {
            connection.disconnect()
        }
    }

    fun saveFileToGallery(context: Context, file: File, fileName: String, mimeType: String?): Uri {
        val video = isVideo(fileName, mimeType)
        val resolvedMime = mimeType?.takeIf { it.isNotBlank() }
            ?: if (video) "video/mp4" else "image/jpeg"
        val collection = if (video) {
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        } else {
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        }
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, sanitizeFileName(fileName))
            put(MediaStore.MediaColumns.MIME_TYPE, resolvedMime)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val relDir = if (video) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES
                put(MediaStore.MediaColumns.RELATIVE_PATH, "$relDir/EchoChat")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
        }
        val resolver = context.contentResolver
        val uri = resolver.insert(collection, values)
            ?: throw IOException("Failed to create MediaStore entry")
        try {
            resolver.openOutputStream(uri)?.use { out ->
                file.inputStream().use { it.copyTo(out, bufferSize = 32 * 1024) }
            } ?: throw IOException("Failed to open MediaStore output stream")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val done = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
                resolver.update(uri, done, null, null)
            }
            return uri
        } catch (err: Throwable) {
            resolver.delete(uri, null, null)
            throw err
        }
    }

    fun shareCachedFile(context: Context, file: File, mimeType: String?) {
        val authority = "${context.packageName}.fileprovider"
        val uri = FileProvider.getUriForFile(context, authority, file)
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = mimeType?.takeIf { it.isNotBlank() } ?: "*/*"
            putExtra(Intent.EXTRA_STREAM, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        val chooser = Intent.createChooser(intent, file.name).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        context.startActivity(chooser)
    }

    private fun openFollowingRedirects(urlString: String, authToken: String?, depth: Int): HttpURLConnection {
        if (depth > 5) throw IOException("Too many redirects")
        val url = URL(urlString)
        val conn = (url.openConnection() as HttpURLConnection).apply {
            connectTimeout = 20_000
            readTimeout = 120_000
            instanceFollowRedirects = false
            // Never forward Bearer auth across redirect hops (e.g. to OSS presigned URLs).
            if (depth == 0 && !authToken.isNullOrBlank()) {
                setRequestProperty("Authorization", "Bearer $authToken")
            }
        }
        val code = conn.responseCode
        if (code in setOf(301, 302, 303, 307, 308)) {
            val location = conn.getHeaderField("Location")
            conn.disconnect()
            if (location.isNullOrBlank()) throw IOException("Redirect without Location header")
            val nextUrl = URL(url, location).toString()
            return openFollowingRedirects(nextUrl, null, depth + 1)
        }
        return conn
    }
}
