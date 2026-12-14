package online.sdmachine.chat

import online.sdmachine.chat.plugins.NativeMediaSaver
import online.sdmachine.chat.plugins.NotificationHelper
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class EchoNativeHelpersTest {
    @Test
    fun sanitizesDownloadFilenamesSafely() {
        assertEquals("photo.jpg", NativeMediaSaver.sanitizeFileName("../../secret/photo.jpg"))
        assertEquals("report.pdf", NativeMediaSaver.sanitizeFileName("C:\\temp\\report.pdf"))
        assertEquals("attachment", NativeMediaSaver.sanitizeFileName("   "))
        assertEquals("attachment", NativeMediaSaver.sanitizeFileName(null))
    }

    @Test
    fun detectsVideoByMimeOrExtension() {
        assertTrue(NativeMediaSaver.isVideo("clip.bin", "video/mp4"))
        assertTrue(NativeMediaSaver.isVideo("round.webm", null))
        assertFalse(NativeMediaSaver.isVideo("avatar.jpg", "image/jpeg"))
    }

    @Test
    fun exposesExpectedNotificationChannelIds() {
        assertEquals("messages_default", NotificationHelper.CHANNEL_DEFAULT)
        assertEquals("messages_silent", NotificationHelper.CHANNEL_SILENT)
    }
}
