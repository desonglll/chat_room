package com.shinoda.chat.core

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale

object DateFormatting {
    private val hmFormatter = DateTimeFormatter.ofPattern("HH:mm", Locale.CHINA)
    private val mdFormatter = DateTimeFormatter.ofPattern("M月d日", Locale.CHINA)
    private val ymdFormatter = DateTimeFormatter.ofPattern("yyyy年M月d日", Locale.CHINA)
    private val mdHmFormatter = DateTimeFormatter.ofPattern("M/d HH:mm", Locale.CHINA)
    private val weekdayFormatter = DateTimeFormatter.ofPattern("EEE", Locale.CHINA)

    fun parseInstant(iso: String?): Instant? {
        if (iso.isNullOrBlank()) return null
        return runCatching { Instant.parse(iso.trim()) }.getOrNull()
            ?: runCatching {
                ZonedDateTime.parse(iso.trim(), DateTimeFormatter.ISO_DATE_TIME).toInstant()
            }.getOrNull()
    }

    fun messageTime(iso: String?): String {
        val instant = parseInstant(iso) ?: return ""
        return instant.atZone(ZoneId.systemDefault()).format(hmFormatter)
    }

    fun clockOrDateTime(iso: String?): String {
        val instant = parseInstant(iso) ?: return "未知"
        val zoned = instant.atZone(ZoneId.systemDefault())
        val today = LocalDate.now(ZoneId.systemDefault())
        return if (zoned.toLocalDate() == today) {
            zoned.format(hmFormatter)
        } else {
            zoned.format(mdHmFormatter)
        }
    }

    fun chatListTime(iso: String?): String {
        val instant = parseInstant(iso) ?: return ""
        val zone = ZoneId.systemDefault()
        val zoned = instant.atZone(zone)
        val today = LocalDate.now(zone)
        val date = zoned.toLocalDate()
        val days = ChronoUnit.DAYS.between(date, today)
        return when {
            days == 0L -> zoned.format(hmFormatter)
            days == 1L -> "昨天"
            days in 2L..6L -> zoned.format(weekdayFormatter)
            date.year == today.year -> zoned.format(mdFormatter)
            else -> zoned.format(ymdFormatter)
        }
    }

    fun dayDivider(iso: String?): String {
        val instant = parseInstant(iso) ?: return ""
        val zone = ZoneId.systemDefault()
        val date = instant.atZone(zone).toLocalDate()
        val today = LocalDate.now(zone)
        return when (ChronoUnit.DAYS.between(date, today)) {
            0L -> "今天"
            1L -> "昨天"
            else -> if (date.year == today.year) date.format(mdFormatter) else date.format(ymdFormatter)
        }
    }

    fun dayKey(iso: String?): String {
        val instant = parseInstant(iso) ?: return ""
        return instant.atZone(ZoneId.systemDefault()).toLocalDate().toString()
    }

    fun formatDurationMs(ms: Int): String {
        val totalSeconds = (ms / 1000).coerceAtLeast(0)
        val mins = totalSeconds / 60
        val secs = totalSeconds % 60
        return String.format(Locale.US, "%d:%02d", mins, secs)
    }

    fun formatFileSize(bytes: Long): String {
        if (bytes < 1024L) return "$bytes B"
        val kb = bytes / 1024.0
        if (kb < 1024.0) return String.format(Locale.US, "%.1f KB", kb)
        val mb = kb / 1024.0
        if (mb < 1024.0) return String.format(Locale.US, "%.1f MB", mb)
        return String.format(Locale.US, "%.2f GB", mb / 1024.0)
    }
}
