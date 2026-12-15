package com.shinoda.chat.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import com.shinoda.chat.core.EchoConfig
import com.shinoda.chat.ui.theme.LocalEchoColors
import kotlin.math.abs

private val AvatarGradients = listOf(
    listOf(Color(0xFF56CCF2), Color(0xFF2F80ED)),
    listOf(Color(0xFF6EE7B7), Color(0xFF10B981)),
    listOf(Color(0xFFFBBF24), Color(0xFFF97316)),
    listOf(Color(0xFFA78BFA), Color(0xFF7C3AED)),
    listOf(Color(0xFFF472B6), Color(0xFFEC4899)),
    listOf(Color(0xFF38BDF8), Color(0xFF0284C7)),
)

@Composable
fun AvatarView(
    title: String,
    avatarEmoji: String = "",
    size: Dp = 44.dp,
    online: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val echo = LocalEchoColors.current
    val palette = AvatarGradients[abs(title.hashCode()) % AvatarGradients.size]
    val isImageAvatar = avatarEmoji.startsWith("/api/") ||
        avatarEmoji.startsWith("http://") ||
        avatarEmoji.startsWith("https://")

    Box(modifier = modifier.size(size)) {
        if (isImageAvatar) {
            AsyncImage(
                model = EchoConfig.resolveUrl(avatarEmoji),
                contentDescription = title,
                contentScale = ContentScale.Crop,
                modifier = Modifier
                    .size(size)
                    .clip(CircleShape)
                    .background(Brush.linearGradient(palette)),
            )
        } else {
            val glyph = avatarEmoji.trim().ifEmpty {
                title.trim().firstOrNull()?.uppercase() ?: "?"
            }
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(size)
                    .clip(CircleShape)
                    .background(Brush.linearGradient(palette)),
            ) {
                Text(
                    text = glyph,
                    color = Color.White,
                    fontSize = (size.value * 0.42f).sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                )
            }
        }

        if (online) {
            val dotSize = (size.value * 0.28f).coerceIn(9f, 14f).dp
            Box(
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .size(dotSize)
                    .clip(CircleShape)
                    .background(echo.onlineDot)
                    .border(2.dp, MaterialTheme.colorScheme.surface, CircleShape),
            )
        }
    }
}
