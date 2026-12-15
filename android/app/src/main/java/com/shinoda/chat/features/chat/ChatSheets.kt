package com.shinoda.chat.features.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import coil.compose.AsyncImage
import com.shinoda.chat.app.AppState
import com.shinoda.chat.core.DateFormatting
import com.shinoda.chat.core.NativeMediaSaver
import com.shinoda.chat.core.models.Attachment
import com.shinoda.chat.core.models.MessageReadDetails
import com.shinoda.chat.core.models.MessageReaderEntry
import com.shinoda.chat.core.models.RoomPresenceMember
import com.shinoda.chat.core.models.RoomPresenceSnapshot
import com.shinoda.chat.ui.components.AvatarView
import com.shinoda.chat.ui.theme.LocalEchoColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ReadReceiptsBottomSheet(
    appState: AppState,
    roomId: String,
    messageId: String,
    receiptTick: Int,
    onDismiss: () -> Unit,
) {
    var details by remember { mutableStateOf<MessageReadDetails?>(null) }
    var error by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(roomId, messageId, receiptTick) {
        val tok = appState.token.value ?: return@LaunchedEffect
        try {
            details = appState.api.getMessageReadReceipts(tok, roomId, messageId)
            error = null
        } catch (e: Exception) {
            error = e.message ?: "加载已读详情失败"
        }
    }

    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 240.dp, max = 540.dp)
                .padding(horizontal = 16.dp, vertical = 8.dp),
        ) {
            Text("消息已读详情", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
            Spacer(Modifier.height(10.dp))
            when {
                error != null -> Text(error!!, color = MaterialTheme.colorScheme.error)
                details == null -> Box(Modifier.fillMaxWidth().height(120.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
                else -> {
                    val d = details!!
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        StatusChip("已读 ${d.readCount}", LocalEchoColors.current.brand)
                        StatusChip("未读 ${d.unreadBy.size}", MaterialTheme.colorScheme.onSurfaceVariant)
                        Spacer(Modifier.weight(1f))
                        Text("共 ${d.totalRecipients} 人", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    Spacer(Modifier.height(12.dp))
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        item {
                            Text("已读成员 (${d.readBy.size})", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        if (d.readBy.isEmpty()) {
                            item { Text("暂无人阅读", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                        } else {
                            items(d.readBy, key = { "r:${it.userId}" }) { reader ->
                                ReaderRow(reader, showReadAt = true)
                            }
                        }
                        item {
                            Spacer(Modifier.height(6.dp))
                            Text("未读成员 (${d.unreadBy.size})", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        if (d.unreadBy.isEmpty()) {
                            item { Text("全部成员已读", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                        } else {
                            items(d.unreadBy, key = { "u:${it.userId}" }) { reader ->
                                ReaderRow(reader, showReadAt = false)
                            }
                        }
                        item { Spacer(Modifier.height(20.dp)) }
                    }
                }
            }
        }
    }
}

@Composable
private fun ReaderRow(entry: MessageReaderEntry, showReadAt: Boolean) {
    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
        AvatarView(title = entry.shownName, avatarEmoji = entry.avatarEmoji, size = 36.dp)
        Spacer(Modifier.width(10.dp))
        Column(modifier = Modifier.weight(1f)) {
            Text(entry.shownName, fontWeight = FontWeight.Medium, fontSize = 14.sp)
            Text("@${entry.username}", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (showReadAt && !entry.readAt.isNullOrBlank()) {
            Text(DateFormatting.clockOrDateTime(entry.readAt), fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RoomPresenceBottomSheet(
    appState: AppState,
    roomId: String,
    onDismiss: () -> Unit,
) {
    var snapshot by remember { mutableStateOf<RoomPresenceSnapshot?>(null) }
    var error by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(roomId) {
        val tok = appState.token.value ?: return@LaunchedEffect
        while (true) {
            try {
                snapshot = appState.api.getRoomPresence(tok, roomId)
                error = null
            } catch (e: Exception) {
                error = e.message ?: "无法加载实时在线状态"
            }
            delay(4_000)
        }
    }

    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 260.dp, max = 580.dp)
                .padding(horizontal = 16.dp, vertical = 8.dp),
        ) {
            val s = snapshot
            Text(
                text = if (s != null) "实时在线 (${s.onlineInRoomCount} 在室 / ${s.onlineTotalCount} 在线 / 共 ${s.totalMembersCount} 人)" else "聊天室实时在线成员",
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.Bold,
            )
            Spacer(Modifier.height(10.dp))
            when {
                error != null && s == null -> Text(error!!, color = MaterialTheme.colorScheme.error)
                s == null -> Box(Modifier.fillMaxWidth().height(120.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
                else -> {
                    val inRoom = s.members.filter { it.state == "in_room" }
                    val elsewhere = s.members.filter { it.state == "online_elsewhere" }
                    val offline = s.members.filter { it.state != "in_room" && it.state != "online_elsewhere" }
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (inRoom.isNotEmpty()) {
                            item { SectionLabel("当前在聊天室内 (${inRoom.size})") }
                            items(inRoom, key = { "ir:${it.userId}" }) { PresenceMemberCard(it) }
                        }
                        if (elsewhere.isNotEmpty()) {
                            item { SectionLabel("在线 · 其他页面 (${elsewhere.size})") }
                            items(elsewhere, key = { "oe:${it.userId}" }) { PresenceMemberCard(it) }
                        }
                        if (offline.isNotEmpty()) {
                            item { SectionLabel("离线 (${offline.size})") }
                            items(offline, key = { "of:${it.userId}" }) { PresenceMemberCard(it) }
                        }
                        item { Spacer(Modifier.height(20.dp)) }
                    }
                }
            }
        }
    }
}

@Composable
private fun SectionLabel(text: String) {
    Text(
        text = text,
        style = MaterialTheme.typography.labelMedium,
        fontWeight = FontWeight.SemiBold,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(top = 4.dp),
    )
}

@Composable
private fun PresenceMemberCard(m: RoomPresenceMember) {
    val echo = LocalEchoColors.current
    val dotColor = when (m.state) {
        "in_room" -> echo.onlineDot
        "online_elsewhere" -> echo.brand
        else -> MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.4f)
    }
    Surface(
        color = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.6f),
        shape = RoundedCornerShape(12.dp),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Row(modifier = Modifier.padding(10.dp), verticalAlignment = Alignment.Top) {
            Box(
                modifier = Modifier
                    .padding(top = 6.dp)
                    .size(9.dp)
                    .clip(CircleShape)
                    .background(dotColor),
            )
            Spacer(Modifier.width(10.dp))
            Column(modifier = Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(m.effectiveName, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                    Spacer(Modifier.width(6.dp))
                    Text("@${m.username}", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                val meta = buildString {
                    if (!m.connectedAt.isNullOrBlank()) {
                        append("上线：${DateFormatting.clockOrDateTime(m.connectedAt)} · ")
                    }
                    append("活跃：${DateFormatting.clockOrDateTime(m.lastActiveAt)}")
                }
                Text(meta, fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (!m.typingContent.isNullOrBlank()) {
                    Spacer(Modifier.height(4.dp))
                    Text(
                        text = "正在输入：${m.typingContent}",
                        fontSize = 12.5.sp,
                        color = echo.brand,
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(8.dp))
                            .background(echo.brand.copy(alpha = 0.12f))
                            .padding(horizontal = 8.dp, vertical = 4.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun StatusChip(text: String, color: Color) {
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(999.dp))
            .background(color.copy(alpha = 0.14f))
            .padding(horizontal = 10.dp, vertical = 3.dp),
    ) {
        Text(text, color = color, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ForwardBottomSheet(
    appState: AppState,
    messageId: String,
    onDismiss: () -> Unit,
) {
    val conversations by appState.conversations.collectAsState()
    val scope = rememberCoroutineScope()

    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(modifier = Modifier.fillMaxWidth().heightIn(max = 460.dp).padding(16.dp)) {
            Text("转发到会话", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
            Spacer(Modifier.height(10.dp))
            LazyColumn {
                items(conversations, key = { it.roomId }) { conv ->
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable {
                                val tok = appState.token.value ?: return@clickable
                                scope.launch {
                                    runCatching {
                                        appState.api.forwardMessages(tok, listOf(messageId), listOf(conv.roomId))
                                        appState.showToast("已转发至 ${conv.displayTitle}")
                                    }.onFailure {
                                        appState.showToast("转发失败：${it.message}")
                                    }
                                    onDismiss()
                                }
                            }
                            .padding(vertical = 10.dp),
                    ) {
                        AvatarView(title = conv.displayTitle, avatarEmoji = conv.avatarEmoji, size = 40.dp)
                        Spacer(Modifier.width(12.dp))
                        Text(conv.displayTitle, fontWeight = FontWeight.Medium)
                    }
                    HorizontalDivider(thickness = 0.5.dp)
                }
            }
        }
    }
}

@Composable
fun PhotoViewerDialog(
    attachment: Attachment,
    authToken: String?,
    onToast: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black),
        ) {
            AsyncImage(
                model = attachment.originalAbsoluteUrl,
                contentDescription = attachment.fileName,
                contentScale = ContentScale.Fit,
                modifier = Modifier.fillMaxSize(),
            )
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .align(Alignment.TopCenter)
                    .padding(horizontal = 12.dp, vertical = 36.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                IconButton(onClick = onDismiss) {
                    Icon(Icons.Rounded.Close, contentDescription = "关闭", tint = Color.White)
                }
                Row {
                    IconButton(onClick = {
                        scope.launch {
                            try {
                                withContext(Dispatchers.IO) {
                                    val file = NativeMediaSaver.downloadToCache(
                                        context,
                                        attachment.originalAbsoluteUrl,
                                        attachment.fileName.ifBlank { "photo.jpg" },
                                        authToken,
                                    )
                                    NativeMediaSaver.saveFileToGallery(context, file, attachment.fileName, attachment.mimeType)
                                }
                                onToast("已保存到系统相册")
                            } catch (e: Exception) {
                                onToast("保存失败：${e.message}")
                            }
                        }
                    }) {
                        Icon(Icons.Rounded.Download, contentDescription = "保存相册", tint = Color.White)
                    }
                    IconButton(onClick = {
                        scope.launch {
                            try {
                                val file = withContext(Dispatchers.IO) {
                                    NativeMediaSaver.downloadToCache(
                                        context,
                                        attachment.originalAbsoluteUrl,
                                        attachment.fileName.ifBlank { "photo.jpg" },
                                        authToken,
                                    )
                                }
                                NativeMediaSaver.shareCachedFile(context, file, attachment.mimeType)
                            } catch (e: Exception) {
                                onToast("分享失败：${e.message}")
                            }
                        }
                    }) {
                        Icon(Icons.Rounded.Share, contentDescription = "系统分享", tint = Color.White)
                    }
                }
            }
        }
    }
}
