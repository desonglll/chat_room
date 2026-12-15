package com.shinoda.chat.features.chat

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.shinoda.chat.app.AppState
import com.shinoda.chat.core.models.Chat
import com.shinoda.chat.core.models.ChatMembership
import com.shinoda.chat.core.models.GroupLockStatus
import com.shinoda.chat.core.models.InviteLink
import com.shinoda.chat.ui.components.AvatarView
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChatInfoBottomSheet(
    appState: AppState,
    roomId: String,
    chat: Chat?,
    lockStatus: GroupLockStatus?,
    onLockChanged: (GroupLockStatus) -> Unit,
    onLeftOrDeleted: () -> Unit,
    onDismiss: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboardManager.current
    var members by remember { mutableStateOf<List<ChatMembership>>(emptyList()) }
    var inviteLinks by remember { mutableStateOf<List<InviteLink>>(emptyList()) }
    var inviteUsername by remember { mutableStateOf("") }
    val isGroup = chat != null && chat.chatType != "private"

    LaunchedEffect(roomId) {
        val tok = appState.token.value ?: return@LaunchedEffect
        if (isGroup) {
            runCatching { appState.api.listChatMembers(tok, roomId) }.getOrNull()?.let { members = it }
            runCatching { appState.api.listInviteLinks(tok, roomId) }.getOrNull()?.let { inviteLinks = it.links }
        }
    }

    ModalBottomSheet(onDismissRequest = onDismiss) {
        LazyColumn(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(max = 600.dp)
                .padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            item {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    AvatarView(title = chat?.title ?: "会话", avatarEmoji = chat?.avatarEmoji.orEmpty(), size = 54.dp)
                    Spacer(Modifier.width(12.dp))
                    Column {
                        Text(chat?.title?.ifBlank { "会话详情" } ?: "会话详情", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                        if (!chat?.description.isNullOrBlank()) {
                            Text(chat!!.description, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
            }

            if (isGroup && lockStatus != null && (lockStatus.canLock || lockStatus.canUnlock)) {
                item {
                    val locked = lockStatus.locked
                    Button(
                        colors = ButtonDefaults.buttonColors(
                            containerColor = if (locked) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error,
                        ),
                        onClick = {
                            val tok = appState.token.value ?: return@Button
                            scope.launch {
                                runCatching {
                                    val updated = appState.api.setGroupLock(tok, roomId, !locked)
                                    onLockChanged(updated)
                                    appState.refreshConversations()
                                    appState.showToast(if (updated.locked) "已紧急锁定群聊" else "已解除锁定")
                                }.onFailure { appState.showToast("操作失败：${it.message}") }
                            }
                        },
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Text(if (locked) "解除群聊锁定" else "紧急锁定群聊")
                    }
                }
            }

            if (isGroup) {
                item {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        OutlinedTextField(
                            value = inviteUsername,
                            onValueChange = { inviteUsername = it },
                            placeholder = { Text("输入用户名邀请入群") },
                            singleLine = true,
                            modifier = Modifier.weight(1f),
                        )
                        Spacer(Modifier.width(8.dp))
                        Button(
                            enabled = inviteUsername.isNotBlank(),
                            onClick = {
                                val tok = appState.token.value ?: return@Button
                                scope.launch {
                                    runCatching {
                                        appState.api.inviteMember(tok, roomId, inviteUsername.trim().removePrefix("@"))
                                        inviteUsername = ""
                                        members = appState.api.listChatMembers(tok, roomId)
                                        appState.showToast("已邀请入群")
                                    }.onFailure { appState.showToast("邀请失败：${it.message}") }
                                }
                            },
                        ) { Text("邀请") }
                    }
                }

                item {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Text("邀请链接 (${inviteLinks.size})", fontWeight = FontWeight.SemiBold)
                        TextButton(onClick = {
                            val tok = appState.token.value ?: return@TextButton
                            scope.launch {
                                runCatching {
                                    val link = appState.api.createInviteLink(tok, roomId)
                                    inviteLinks = listOf(link) + inviteLinks
                                    clipboard.setText(AnnotatedString(link.shareUrl))
                                    appState.showToast("已创建并复制邀请链接")
                                }
                            }
                        }) { Text("生成链接") }
                    }
                    inviteLinks.take(3).forEach { link ->
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier.fillMaxWidth().padding(vertical = 2.dp),
                        ) {
                            Text(link.shareUrl, fontSize = 12.sp, modifier = Modifier.weight(1f), maxLines = 1)
                            TextButton(onClick = {
                                clipboard.setText(AnnotatedString(link.shareUrl))
                                appState.showToast("已复制链接")
                            }) { Text("复制") }
                        }
                    }
                }

                item {
                    HorizontalDivider()
                    Text("群成员 (${members.size})", fontWeight = FontWeight.SemiBold)
                }

                items(members, key = { it.userId }) { m ->
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                        AvatarView(title = m.effectiveName, avatarEmoji = m.avatarEmoji, size = 36.dp)
                        Spacer(Modifier.width(10.dp))
                        Column(modifier = Modifier.weight(1f)) {
                            Text(m.effectiveName, fontWeight = FontWeight.Medium, fontSize = 14.sp)
                            Text("@${m.username} · ${m.role}", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }

                item {
                    HorizontalDivider()
                    OutlinedButton(
                        colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.error),
                        onClick = {
                            val tok = appState.token.value ?: return@OutlinedButton
                            scope.launch {
                                runCatching {
                                    if (chat?.membershipRole == "owner") appState.api.deleteChat(tok, roomId)
                                    else appState.api.leaveChat(tok, roomId)
                                    appState.refreshConversations()
                                    onDismiss()
                                    onLeftOrDeleted()
                                }.onFailure { appState.showToast("操作失败：${it.message}") }
                            }
                        },
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Text(if (chat?.membershipRole == "owner") "解散群聊" else "退出群聊")
                    }
                    Spacer(Modifier.height(24.dp))
                }
            }
        }
    }
}
