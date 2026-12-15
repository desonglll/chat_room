package com.shinoda.chat.features.chat

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bookmark
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Description
import androidx.compose.material.icons.rounded.DoneAll
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.ErrorOutline
import androidx.compose.material.icons.rounded.Forward
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.PushPin
import androidx.compose.material.icons.rounded.Reply
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import com.shinoda.chat.core.DateFormatting
import com.shinoda.chat.core.VoicePlaybackState
import com.shinoda.chat.core.models.Attachment
import com.shinoda.chat.core.models.ChatMessage
import com.shinoda.chat.core.models.DeliveryState
import com.shinoda.chat.core.models.MessageReadSummary
import com.shinoda.chat.ui.components.AvatarView
import com.shinoda.chat.ui.theme.LocalEchoColors

private val QuickReactions = listOf("👍", "❤️", "😂", "🔥", "🎉", "🙏")

@OptIn(ExperimentalFoundationApi::class, ExperimentalLayoutApi::class)
@Composable
fun MessageBubbleRow(
    message: ChatMessage,
    isOutgoing: Boolean,
    showSender: Boolean,
    showAvatar: Boolean,
    viewerId: String,
    readSummary: MessageReadSummary?,
    playback: VoicePlaybackState,
    onCopy: () -> Unit,
    onReply: () -> Unit,
    onEdit: () -> Unit,
    onRecall: () -> Unit,
    onTogglePin: () -> Unit,
    onForward: () -> Unit,
    onFavorite: () -> Unit,
    onReact: (String) -> Unit,
    onRetry: () -> Unit,
    onViewReadReceipts: () -> Unit,
    onOpenImage: (Attachment) -> Unit,
    onDownloadFile: (Attachment) -> Unit,
    onToggleVoice: () -> Unit,
) {
    val echo = LocalEchoColors.current
    var menuOpen by remember { mutableStateOf(false) }

    val bubbleBg = if (isOutgoing) echo.bubbleOut else echo.bubbleIn
    val textColor = if (isOutgoing) echo.bubbleOutText else echo.bubbleInText
    val metaColor = if (isOutgoing) echo.bubbleOutMeta else echo.bubbleInMeta

    val bubbleShape = if (isOutgoing) {
        RoundedCornerShape(topStart = 18.dp, topEnd = 18.dp, bottomStart = 18.dp, bottomEnd = 5.dp)
    } else {
        RoundedCornerShape(topStart = 18.dp, topEnd = 18.dp, bottomStart = 5.dp, bottomEnd = 18.dp)
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 10.dp, vertical = 2.dp),
        horizontalArrangement = if (isOutgoing) Arrangement.End else Arrangement.Start,
        verticalAlignment = Alignment.Bottom,
    ) {
        if (!isOutgoing) {
            if (showAvatar) {
                AvatarView(title = message.sender, avatarEmoji = message.senderAvatar, size = 32.dp)
                Spacer(Modifier.width(6.dp))
            } else {
                Spacer(Modifier.width(38.dp))
            }
        }

        Box {
            Surface(
                color = bubbleBg,
                shape = bubbleShape,
                tonalElevation = if (isOutgoing) 0.dp else 1.dp,
                shadowElevation = 0.5.dp,
                modifier = Modifier
                    .widthIn(min = 76.dp, max = 296.dp)
                    .combinedClickable(
                        onClick = {
                            if (message.deliveryState == DeliveryState.FAILED) onRetry()
                        },
                        onLongClick = { if (!message.isRecalled) menuOpen = true },
                    ),
            ) {
                Column(modifier = Modifier.padding(horizontal = 11.dp, vertical = 7.dp)) {
                    if (showSender && !isOutgoing) {
                        Text(
                            text = message.sender,
                            color = echo.brand,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Spacer(Modifier.height(2.dp))
                    }

                    if (!message.isRecalled && message.forwardedFrom != null) {
                        Text(
                            text = "转发自 ${message.forwardedFrom.sender}",
                            color = metaColor,
                            fontSize = 11.sp,
                            fontStyle = FontStyle.Italic,
                        )
                        Spacer(Modifier.height(2.dp))
                    }

                    if (!message.isRecalled && message.replyTo != null) {
                        val reply = message.replyTo
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(8.dp))
                                .background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.06f))
                                .padding(horizontal = 8.dp, vertical = 5.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .width(3.dp)
                                    .height(28.dp)
                                    .clip(RoundedCornerShape(2.dp))
                                    .background(echo.brand),
                            )
                            Spacer(Modifier.width(6.dp))
                            Column {
                                Text(
                                    text = reply.sender,
                                    fontSize = 11.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = echo.brand,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = if (reply.recalled) "消息已撤回"
                                    else reply.content.ifBlank { reply.attachmentFileName ?: "[附件]" },
                                    fontSize = 11.5.sp,
                                    color = textColor.copy(alpha = 0.8f),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                        Spacer(Modifier.height(5.dp))
                    }

                    if (message.isRecalled) {
                        Text(
                            text = "消息已撤回",
                            color = metaColor,
                            fontStyle = FontStyle.Italic,
                            fontSize = 14.sp,
                        )
                    } else {
                        val att = message.attachment
                        if (message.voice != null) {
                            VoiceBubbleBody(
                                message = message,
                                playback = playback,
                                accentColor = echo.brand,
                                textColor = textColor,
                                onToggle = onToggleVoice,
                            )
                        } else if (att != null && att.isImage) {
                            AsyncImage(
                                model = att.previewAbsoluteUrl,
                                contentDescription = att.fileName,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .aspectRatio(4f / 3f)
                                    .clip(RoundedCornerShape(12.dp))
                                    .background(MaterialTheme.colorScheme.surfaceVariant)
                                    .clickable { onOpenImage(att) },
                            )
                            if (message.content.isNotBlank()) Spacer(Modifier.height(5.dp))
                        } else if (att != null) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(10.dp))
                                    .background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.06f))
                                    .clickable { onDownloadFile(att) }
                                    .padding(8.dp),
                            ) {
                                Icon(Icons.Rounded.Description, null, tint = echo.brand, modifier = Modifier.size(24.dp))
                                Spacer(Modifier.width(8.dp))
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = att.fileName.ifBlank { "附件文件" },
                                        color = textColor,
                                        fontSize = 13.sp,
                                        fontWeight = FontWeight.Medium,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    Text(
                                        text = DateFormatting.formatFileSize(att.sizeBytes),
                                        color = metaColor,
                                        fontSize = 11.sp,
                                    )
                                }
                            }
                            if (message.content.isNotBlank()) Spacer(Modifier.height(5.dp))
                        }

                        if (message.content.isNotBlank()) {
                            Text(
                                text = message.content,
                                color = textColor,
                                fontSize = 15.sp,
                                lineHeight = 20.sp,
                            )
                        }
                    }

                    if (!message.isRecalled && message.reactions.isNotEmpty()) {
                        Spacer(Modifier.height(5.dp))
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            for (reaction in message.reactions) {
                                val mine = viewerId in reaction.userIds
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(999.dp))
                                        .background(
                                            if (mine) echo.brand.copy(alpha = 0.2f)
                                            else MaterialTheme.colorScheme.onSurface.copy(alpha = 0.07f),
                                        )
                                        .clickable { onReact(reaction.emoji) }
                                        .padding(horizontal = 7.dp, vertical = 2.dp),
                                ) {
                                    Text(reaction.emoji, fontSize = 13.sp)
                                    Spacer(Modifier.width(3.dp))
                                    Text(
                                        text = reaction.userIds.size.toString(),
                                        fontSize = 11.sp,
                                        color = if (mine) echo.brand else textColor,
                                        fontWeight = FontWeight.Medium,
                                    )
                                }
                            }
                        }
                    }

                    // Bottom-right meta row (never overlaps text in native Column layout!).
                    Spacer(Modifier.height(3.dp))
                    Row(
                        modifier = Modifier.align(Alignment.End),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        if (message.isEdited && !message.isRecalled) {
                            Text("已编辑", fontSize = 10.5.sp, color = metaColor)
                        }
                        Text(
                            text = DateFormatting.messageTime(message.createdAt),
                            fontSize = 10.5.sp,
                            color = metaColor,
                        )
                        if (isOutgoing) {
                            val isRead = (readSummary?.readCount ?: 0) > 0
                            val showGroupBadge = readSummary != null && readSummary.totalRecipients > 1 &&
                                message.deliveryState != DeliveryState.SENDING &&
                                message.deliveryState != DeliveryState.FAILED
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                modifier = if (!message.id.startsWith("local:") && message.deliveryState != DeliveryState.FAILED) {
                                    Modifier.clip(RoundedCornerShape(4.dp)).clickable { onViewReadReceipts() }
                                } else {
                                    Modifier
                                },
                            ) {
                                if (showGroupBadge && readSummary != null) {
                                    Text(
                                        text = "${readSummary.readCount}/${readSummary.totalRecipients}",
                                        fontSize = 10.5.sp,
                                        color = if (isRead) echo.brand else metaColor,
                                        fontWeight = FontWeight.Medium,
                                    )
                                    Spacer(Modifier.width(2.dp))
                                }
                                when (message.deliveryState) {
                                    DeliveryState.SENDING -> Icon(
                                        Icons.Rounded.Schedule,
                                        contentDescription = "发送中",
                                        tint = metaColor,
                                        modifier = Modifier.size(13.dp),
                                    )
                                    DeliveryState.FAILED -> Icon(
                                        Icons.Rounded.ErrorOutline,
                                        contentDescription = "发送失败，点击重试",
                                        tint = echo.danger,
                                        modifier = Modifier.size(14.dp),
                                    )
                                    else -> Icon(
                                        imageVector = if (isRead) Icons.Rounded.DoneAll else Icons.Rounded.Check,
                                        contentDescription = if (isRead) "已读" else "已发送",
                                        tint = if (isRead) echo.brand else metaColor,
                                        modifier = Modifier.size(14.dp),
                                    )
                                }
                            }
                        }
                    }
                }
            }

            DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                Row(
                    modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    for (emoji in QuickReactions) {
                        Text(
                            text = emoji,
                            fontSize = 20.sp,
                            modifier = Modifier
                                .clip(CircleShape)
                                .clickable {
                                    menuOpen = false
                                    onReact(emoji)
                                }
                                .padding(4.dp),
                        )
                    }
                }
                DropdownMenuItem(
                    text = { Text("回复") },
                    leadingIcon = { Icon(Icons.Rounded.Reply, null) },
                    onClick = { menuOpen = false; onReply() },
                )
                if (message.content.isNotBlank()) {
                    DropdownMenuItem(
                        text = { Text("复制文本") },
                        leadingIcon = { Icon(Icons.Rounded.ContentCopy, null) },
                        onClick = { menuOpen = false; onCopy() },
                    )
                }
                if (isOutgoing && !message.id.startsWith("local:")) {
                    DropdownMenuItem(
                        text = { Text("已读详情") },
                        leadingIcon = { Icon(Icons.Rounded.Visibility, null) },
                        onClick = { menuOpen = false; onViewReadReceipts() },
                    )
                }
                if (isOutgoing && message.content.isNotBlank() && !message.id.startsWith("local:")) {
                    DropdownMenuItem(
                        text = { Text("编辑消息") },
                        leadingIcon = { Icon(Icons.Rounded.Edit, null) },
                        onClick = { menuOpen = false; onEdit() },
                    )
                }
                DropdownMenuItem(
                    text = { Text("转发") },
                    leadingIcon = { Icon(Icons.Rounded.Forward, null) },
                    onClick = { menuOpen = false; onForward() },
                )
                DropdownMenuItem(
                    text = { Text("置顶 / 取消置顶") },
                    leadingIcon = { Icon(Icons.Rounded.PushPin, null) },
                    onClick = { menuOpen = false; onTogglePin() },
                )
                DropdownMenuItem(
                    text = { Text("保存到收藏夹") },
                    leadingIcon = { Icon(Icons.Rounded.Bookmark, null) },
                    onClick = { menuOpen = false; onFavorite() },
                )
                if (isOutgoing && !message.id.startsWith("local:")) {
                    DropdownMenuItem(
                        text = { Text("撤回消息", color = echo.danger) },
                        leadingIcon = { Icon(Icons.Rounded.Delete, null, tint = echo.danger) },
                        onClick = { menuOpen = false; onRecall() },
                    )
                }
            }
        }
    }
}

@Composable
private fun VoiceBubbleBody(
    message: ChatMessage,
    playback: VoicePlaybackState,
    accentColor: androidx.compose.ui.graphics.Color,
    textColor: androidx.compose.ui.graphics.Color,
    onToggle: () -> Unit,
) {
    val active = playback.messageId == message.id
    val playing = active && playback.isPlaying
    val duration = message.voice?.durationMs ?: playback.durationMs

    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.width(210.dp),
    ) {
        IconButton(
            onClick = onToggle,
            modifier = Modifier
                .size(36.dp)
                .clip(CircleShape)
                .background(accentColor),
        ) {
            Icon(
                imageVector = if (playing) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                contentDescription = if (playing) "暂停" else "播放语音",
                tint = androidx.compose.ui.graphics.Color.White,
            )
        }
        Spacer(Modifier.width(8.dp))
        Column(modifier = Modifier.weight(1f)) {
            LinearProgressIndicator(
                progress = { if (active) playback.progress else 0f },
                modifier = Modifier
                    .fillMaxWidth()
                    .height(4.dp)
                    .clip(RoundedCornerShape(2.dp)),
            )
            Spacer(Modifier.height(4.dp))
            Text(
                text = DateFormatting.formatDurationMs(if (active && playback.positionMs > 0) playback.positionMs else duration),
                fontSize = 11.sp,
                color = textColor.copy(alpha = 0.75f),
            )
        }
    }
}
