package com.shinoda.chat.features.contacts

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.PersonAdd
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.shinoda.chat.app.AppState
import com.shinoda.chat.core.network.lookupUserByUsername
import com.shinoda.chat.core.network.openDirectChat
import com.shinoda.chat.core.network.respondFriendRequest
import com.shinoda.chat.core.network.sendFriendRequest
import com.shinoda.chat.ui.components.AvatarView
import com.shinoda.chat.ui.theme.LocalEchoColors
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ContactsScreen(
    appState: AppState,
    onOpenChat: (String) -> Unit,
) {
    val friends by appState.friends.collectAsState()
    val requests by appState.incomingRequests.collectAsState()
    val statuses by appState.userStatuses.collectAsState()
    val scope = rememberCoroutineScope()

    var refreshing by remember { mutableStateOf(false) }
    var showAddDialog by remember { mutableStateOf(false) }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("联系人", fontWeight = FontWeight.Bold) },
                actions = {
                    IconButton(onClick = { showAddDialog = true }) {
                        Icon(Icons.Rounded.PersonAdd, contentDescription = "添加好友")
                    }
                },
            )
        },
    ) { padding ->
        PullToRefreshBox(
            isRefreshing = refreshing,
            onRefresh = {
                refreshing = true
                scope.launch {
                    appState.refreshContacts()
                    refreshing = false
                }
            },
            modifier = Modifier.fillMaxSize().padding(padding),
        ) {
            LazyColumn(modifier = Modifier.fillMaxSize()) {
                if (requests.isNotEmpty()) {
                    item {
                        Text(
                            text = "新的好友请求 (${requests.size})",
                            style = MaterialTheme.typography.labelLarge,
                            color = MaterialTheme.colorScheme.primary,
                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                        )
                    }
                    items(requests, key = { it.key }) { req ->
                        Surface(
                            color = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.45f),
                            shape = RoundedCornerShape(12.dp),
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 12.dp, vertical = 4.dp),
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                modifier = Modifier.padding(10.dp),
                            ) {
                                AvatarView(title = req.user.effectiveName, avatarEmoji = req.user.avatarEmoji, size = 42.dp)
                                Spacer(Modifier.width(10.dp))
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(req.user.effectiveName, fontWeight = FontWeight.SemiBold)
                                    Text("@${req.user.username}", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                                OutlinedButton(onClick = {
                                    val tok = appState.token.value ?: return@OutlinedButton
                                    scope.launch {
                                        runCatching {
                                            appState.api.respondFriendRequest(tok, req.user.id, accept = false)
                                            appState.refreshContacts()
                                        }
                                    }
                                }) { Text("拒绝") }
                                Spacer(Modifier.width(6.dp))
                                Button(onClick = {
                                    val tok = appState.token.value ?: return@Button
                                    scope.launch {
                                        runCatching {
                                            appState.api.respondFriendRequest(tok, req.user.id, accept = true)
                                            appState.refreshContacts()
                                            appState.showToast("已添加好友")
                                        }
                                    }
                                }) { Text("同意") }
                            }
                        }
                    }
                }

                if (friends.isEmpty()) {
                    item {
                        Box(Modifier.fillMaxWidth().height(260.dp), contentAlignment = Alignment.Center) {
                            Text("暂无好友，点击右上角添加联系人", color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                } else {
                    item {
                        Text(
                            text = "全部好友 (${friends.size})",
                            style = MaterialTheme.typography.labelLarge,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                        )
                    }
                    items(friends, key = { it.id }) { friend ->
                        val st = statuses[friend.id]
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    val tok = appState.token.value ?: return@clickable
                                    scope.launch {
                                        runCatching {
                                            val roomId = appState.api.openDirectChat(tok, friend.id)
                                            appState.refreshConversations()
                                            onOpenChat(roomId)
                                        }.onFailure { appState.showToast("打开私聊失败：${it.message}") }
                                    }
                                }
                                .padding(horizontal = 16.dp, vertical = 10.dp),
                        ) {
                            AvatarView(
                                title = friend.effectiveName,
                                avatarEmoji = friend.avatarEmoji,
                                size = 46.dp,
                                online = st?.isOnline == true,
                            )
                            Spacer(Modifier.width(12.dp))
                            Column(modifier = Modifier.weight(1f)) {
                                Text(friend.effectiveName, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                                Text(
                                    text = st?.localizedText?.ifBlank { "@${friend.username}" } ?: "@${friend.username}",
                                    fontSize = 12.5.sp,
                                    color = if (st?.isOnline == true) LocalEchoColors.current.brand else MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                        HorizontalDivider(modifier = Modifier.padding(start = 74.dp), thickness = 0.5.dp)
                    }
                }
            }
        }
    }

    if (showAddDialog) {
        var username by remember { mutableStateOf("") }
        var error by remember { mutableStateOf<String?>(null) }
        var busy by remember { mutableStateOf(false) }

        AlertDialog(
            onDismissRequest = { showAddDialog = false },
            title = { Text("添加好友") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = username,
                        onValueChange = { username = it },
                        label = { Text("对方用户名（如 @bob）") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    if (error != null) Text(error!!, color = MaterialTheme.colorScheme.error, fontSize = 12.sp)
                }
            },
            confirmButton = {
                TextButton(
                    enabled = !busy && username.isNotBlank(),
                    onClick = {
                        val tok = appState.token.value ?: return@TextButton
                        busy = true
                        error = null
                        scope.launch {
                            try {
                                val user = appState.api.lookupUserByUsername(tok, username)
                                appState.api.sendFriendRequest(tok, user.id)
                                appState.showToast("已向 ${user.effectiveName} 发送好友请求")
                                showAddDialog = false
                            } catch (e: Exception) {
                                error = e.message ?: "发送失败"
                            } finally {
                                busy = false
                            }
                        }
                    },
                ) { Text("发送请求") }
            },
            dismissButton = { TextButton(onClick = { showAddDialog = false }) { Text("取消") } },
        )
    }
}
