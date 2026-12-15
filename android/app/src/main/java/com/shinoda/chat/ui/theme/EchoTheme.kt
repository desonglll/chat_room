package com.shinoda.chat.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color

data class EchoColors(
    val brand: Color,
    val chatCanvas: Color,
    val bubbleOut: Color,
    val bubbleOutText: Color,
    val bubbleOutMeta: Color,
    val bubbleIn: Color,
    val bubbleInText: Color,
    val bubbleInMeta: Color,
    val onlineDot: Color,
    val danger: Color,
    val surfaceElevated: Color,
    val subtleBorder: Color,
)

private val LightEchoColors = EchoColors(
    brand = Color(0xFF2EA6FF),
    chatCanvas = Color(0xFFEFF3F8),
    bubbleOut = Color(0xFFDFF1FF),
    bubbleOutText = Color(0xFF0E1B2A),
    bubbleOutMeta = Color(0xFF4B7599),
    bubbleIn = Color(0xFFFFFFFF),
    bubbleInText = Color(0xFF14181F),
    bubbleInMeta = Color(0xFF7B8794),
    onlineDot = Color(0xFF22C55E),
    danger = Color(0xFFE53935),
    surfaceElevated = Color(0xFFF6F8FA),
    subtleBorder = Color(0xFFE2E8F0),
)

private val DarkEchoColors = EchoColors(
    brand = Color(0xFF4EB5FF),
    chatCanvas = Color(0xFF0E1621),
    bubbleOut = Color(0xFF2B5278),
    bubbleOutText = Color(0xFFF3F6FA),
    bubbleOutMeta = Color(0xFF9AC5EB),
    bubbleIn = Color(0xFF182533),
    bubbleInText = Color(0xFFE8EEF5),
    bubbleInMeta = Color(0xFF8395A7),
    onlineDot = Color(0xFF34D399),
    danger = Color(0xFFFF6B6B),
    surfaceElevated = Color(0xFF17212B),
    subtleBorder = Color(0xFF243447),
)

private val LightScheme = lightColorScheme(
    primary = Color(0xFF2EA6FF),
    onPrimary = Color.White,
    primaryContainer = Color(0xFFD9EFFF),
    onPrimaryContainer = Color(0xFF003258),
    secondary = Color(0xFF53687E),
    onSecondary = Color.White,
    background = Color(0xFFFFFFFF),
    onBackground = Color(0xFF14181F),
    surface = Color(0xFFFFFFFF),
    onSurface = Color(0xFF14181F),
    surfaceVariant = Color(0xFFF2F5F8),
    onSurfaceVariant = Color(0xFF5F6C7B),
    outline = Color(0xFFD9E1EA),
    error = Color(0xFFE53935),
)

private val DarkScheme = darkColorScheme(
    primary = Color(0xFF4EB5FF),
    onPrimary = Color(0xFF052036),
    primaryContainer = Color(0xFF1D4263),
    onPrimaryContainer = Color(0xFFD3ECFF),
    secondary = Color(0xFF8DA2B5),
    onSecondary = Color(0xFF102030),
    background = Color(0xFF0F141A),
    onBackground = Color(0xFFEBF0F6),
    surface = Color(0xFF17212B),
    onSurface = Color(0xFFEBF0F6),
    surfaceVariant = Color(0xFF202E3D),
    onSurfaceVariant = Color(0xFF8FA3B8),
    outline = Color(0xFF2B3C4E),
    error = Color(0xFFFF6B6B),
)

val LocalEchoColors = staticCompositionLocalOf { LightEchoColors }

@Composable
fun EchoTheme(
    themeMode: String = "system",
    content: @Composable () -> Unit,
) {
    val darkTheme = when (themeMode) {
        "dark" -> true
        "light" -> false
        else -> isSystemInDarkTheme()
    }
    val colors = if (darkTheme) DarkEchoColors else LightEchoColors
    val scheme = if (darkTheme) DarkScheme else LightScheme

    CompositionLocalProvider(LocalEchoColors provides colors) {
        MaterialTheme(
            colorScheme = scheme,
            content = content,
        )
    }
}
