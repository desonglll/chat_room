package com.shinoda.chat.features.chats

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Archive
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.GroupAdd
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.NotificationsOff
import androidx.compose.material.icons.rounded.PushPin
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.shinoda.chat.app.AppState
import com.shinoda.chat.core.DateFormatting
import com.shinoda.chat.core.models.ConversationSummary
import com.shinoda.chat.core.network.lookupUserByUsername
import com.shinoda.chat.core.network.openDirectChat
import com.shinoda.chat.ui.components.AvatarView
import com.shinoda.chat.ui.theme.LocalEchoColors
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChatListScreen(
    appState: AppState,
    onOpenChat: (String) -> Unit,
) {
    val conversations by appState.conversations.collectAsState()
    val userStatuses by appState.userStatuses.collectAsState()
    val scope = rememberCoroutineScope()

    var query by remember { mutableStateOf("") }
    var searchExpanded by remember { mutableStateOf(false) }
    var showArchived by remember { mutableStateOf(false) }
    var refreshing by remember { mutableStateOf(false) }
    var showNewGroupDialog by remember { mutableStateOf(false) }
    var showJoinDialog by remember { mutableStateOf(false) }
    var showStartDmDialog by remember { mutableStateOf(false) }
    var fabMenuOpen by remember { mutableStateOf(false) }

    val filtered = remember(conversations, query, showArchived) {
        conversations
            .filter { it.preferences.isArchived == showArchived }
            .filter {
                val q = query.trim().lowercase()
                q.isEmpty() ||
                    it.displayTitle.lowercase().contains(q) ||
                    (it.lastMessage?.previewText?.lowercase()?.contains(q) == true)
            }
            .sortedWith(
                compareByDescending<ConversationSummary> { it.preferences.isPinned }
                    .thenByDescending { it.lastActivityAt },
            )
    }
    val archivedCount = remember(conversations) { conversations.count { it.preferences.isArchived } }

    Scaffold(
        topBar = {
            TopAppBar(
                title = {
                    if (searchExpanded) {
                        OutlinedTextField(
                            value = query,
                            onValueChange = { query = it },
                            placeholder = { Text("搜索会话或消息…") },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth(),
                            shape = RoundedCornerShape(12.dp),
                        )
                    } else {
                        Text(
                            text = if (showArchived) "已归档会话" else "Echo Chat",
                            fontWeight = FontWeight.Bold,
                        )
                    }
                },
                actions = {
                    if (searchExpanded) {
                        IconButton(onClick = { searchExpanded = false; query = "" }) {
                            Icon(Icons.Rounded.Close, contentDescription = "关闭搜索")
                        }
                    } else {
                        IconButton(onClick = { searchExpanded = true }) {
                            Icon(Icons.Rounded.Search, contentDescription = "搜索")
                        }
                        if (archivedCount > 0 || showArchived) {
                            IconButton(onClick = { showArchived = !showArchived }) {
                                Icon(Icons.Rounded.Archive, contentDescription = "切换归档")
                            }
                        }
                    }
                },
            )
        },
        floatingActionButton = {
            Box {
                FloatingActionButton(
                    onClick = { fabMenuOpen = true },
                    containerColor = MaterialTheme.colorScheme.primary,
                    contentColor = MaterialTheme.colorScheme.onPrimary,
                ) {
                    Icon(Icons.Rounded.Add, contentDescription = "新建会话")
                }
                DropdownMenu(expanded = fabMenuOpen, onDismissRequest = { fabMenuOpen = false }) {
                    DropdownMenuItem(
                        text = { Text("发起私聊（按用户名）") },
                        onClick = { fabMenuOpen = false; showStartDmDialog = true },
                    )
                    DropdownMenuItem(
                        text = { Text("新建群聊") },
                        leadingIcon = { Icon(Icons.Rounded.GroupAdd, null) },
                        onClick = { fabMenuOpen = false; showNewGroupDialog = true },
                    )
                    DropdownMenuItem(
                        text = { Text("通过邀请码 / 链接加入群聊") },
                        onClick = { fabMenuOpen = false; showJoinDialog = true },
                    )
                }
            }
        },
    ) { padding ->
        PullToRefreshBox(
            isRefreshing = refreshing,
            onRefresh = {
                refreshing = true
                scope.launch {
                    appState.refreshConversations()
                    appState.refreshContacts()
                    refreshing = false
                }
            },
            modifier = Modifier
                .fillMaxSize()
                .padding(padding),
        ) {
            if (filtered.isEmpty()) {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text(
                        text = if (showArchived) "没有已归档的会话" else "暂无会话，点击右下角 + 发起聊天",
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            } else {
                LazyColumn(modifier = Modifier.fillMaxSize()) {
                    items(filtered, key = { it.roomId }) { conv ->
                        val peerOnline = conv.peer?.id?.let { userStatuses[it]?.isOnline == true } == true
                        ConversationRow(
                            conv = conv,
                            online = peerOnline,
                            onClick = { onOpenChat(conv.roomId) },
                            onTogglePin = {
                                val tok = appState.token.value ?: return@ConversationRow
                                scope.launch {
                                    runCatching {
                                        appState.api.updateConversationPreferences(
                                            tok,
                                            conv.roomId,
                                            isPinned = !conv.preferences.isPinned,
                                        )
                                        appState.refreshConversations()
                                    }
                                }
                            },
                            onToggleMute = {
                                val tok = appState.token.value ?: return@ConversationRow
                                scope.launch {
                                    runCatching {
                                        appState.api.updateConversationPreferences(
                                            tok,
                                            conv.roomId,
                                            notificationLevel = if (conv.preferences.isMuted) "all" else "none",
                                        )
                                        appState.refreshConversations()
                                    }
                                }
                            },
                            onToggleArchive = {
                                val tok = appState.token.value ?: return@ConversationRow
                                scope.launch {
                                    runCatching {
                                        appState.api.updateConversationPreferences(
                                            tok,
                                            conv.roomId,
                                            isArchived = !conv.preferences.isArchived,
                                        )
                                        appState.refreshConversations()
                                    }
                                }
                            },
                        )
                        HorizontalDivider(
                            modifier = Modifier.padding(start = 76.dp),
                            color = LocalEchoColors.current.subtleBorder,
                            thickness = 0.5.dp,
                        )
                    }
                }
            }
        }
    }

    if (showNewGroupDialog) {
        NewGroupDialog(
            appState = appState,
            onDismiss = { showNewGroupDialog = false },
            onCreated = { roomId ->
                showNewGroupDialog = false
                onOpenChat(roomId)
            },
        )
    }

    if (showJoinDialog) {
        JoinByInviteDialog(
            appState = appState,
            onDismiss = { showJoinDialog = false },
            onJoined = { roomId ->
                showJoinDialog = false
                onOpenChat(roomId)
            },
        )
    }

    if (showStartDmDialog) {
        StartDirectChatDialog(
            appState = appState,
            onDismiss = { showStartDmDialog = false },
            onOpened = { roomId ->
                showStartDmDialog = false
                onOpenChat(roomId)
            },
        )
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ConversationRow(
    conv: ConversationSummary,
    online: Boolean,
    onClick: () -> Unit,
    onTogglePin: () -> Unit,
    onToggleMute: () -> Unit,
    onToggleArchive: () -> Unit,
) {
    var menuOpen by remember { mutableStateOf(false) }

    Box {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .combinedClickable(
                    onClick = onClick,
                    onLongClick = { menuOpen = true },
                )
                .padding(horizontal = 16.dp, vertical = 11.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            AvatarView(
                title = conv.displayTitle,
                avatarEmoji = conv.avatarEmoji.ifBlank { conv.peer?.avatarEmoji.orEmpty() },
                size = 50.dp,
                online = online,
            )
            Spacer(Modifier.width(12.dp))
            Column(modifier = Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (conv.locked) {
                        Icon(
                            Icons.Rounded.Lock,
                            contentDescription = "已锁定",
                            tint = MaterialTheme.colorScheme.error,
                            modifier = Modifier.size(14.dp).padding(end = 3.dp),
                        )
                    }
                    Text(
                        text = conv.displayTitle,
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    Spacer(Modifier.width(6.dp))
                    Text(
                        text = DateFormatting.chatListTime(conv.lastMessage?.createdAt ?: conv.lastActivityAt),
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                Spacer(Modifier.height(3.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    val subtitle = if (conv.locked) {
                        "该群聊已紧急锁定"
                    } else {
                        val lm = conv.lastMessage
                        if (lm == null) {
                            conv.description.ifBlank { "暂无消息" }
                        } else if (conv.isDirect || lm.recalled) {
                            lm.previewText
                        } else {
                            "${lm.sender}: ${lm.previewText}"
                        }
                    }
                    Text(
                        text = subtitle,
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    if (conv.preferences.isMuted) {
                        Icon(
                            Icons.Rounded.NotificationsOff,
                            contentDescription = "已静音",
                            tint = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(start = 4.dp).size(15.dp),
                        )
                    }
                    if (conv.preferences.isPinned) {
                        Icon(
                            Icons.Rounded.PushPin,
                            contentDescription = "已置顶",
                            tint = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(start = 4.dp).size(15.dp),
                        )
                    }
                    if (conv.unreadCount > 0 && !conv.locked) {
                        Spacer(Modifier.width(6.dp))
                        Box(
                            contentAlignment = Alignment.Center,
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(
                                    if (conv.preferences.isMuted) {
                                        MaterialTheme.colorScheme.surfaceVariant
                                    } else {
                                        MaterialTheme.colorScheme.primary
                                    },
                                )
                                .padding(horizontal = 7.dp, vertical = 2.dp),
                        ) {
                            Text(
                                text = if (conv.unreadCount > 99) "99+" else conv.unreadCount.toString(),
                                color = if (conv.preferences.isMuted) {
                                    MaterialTheme.colorScheme.onSurfaceVariant
                                } else {
                                    MaterialTheme.colorScheme.onPrimary
                                },
                                fontSize = 11.sp,
                                fontWeight = FontWeight.Bold,
                            )
                        }
                    }
                }
            }
        }
        DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
            DropdownMenuItem(
                text = { Text(if (conv.preferences.isPinned) "取消置顶" else "置顶会话") },
                onClick = { menuOpen = false; onTogglePin() },
            )
            DropdownMenuItem(
                text = { Text(if (conv.preferences.isMuted) "恢复通知" else "静音通知") },
                onClick = { menuOpen = false; onToggleMute() },
            )
            DropdownMenuItem(
                text = { Text(if (conv.preferences.isArchived) "取消归档" else "归档会话") },
                onClick = { menuOpen = false; onToggleArchive() },
            )
        }
    }
}

@Composable
private fun NewGroupDialog(appState: AppState, onDismiss: () -> Unit, onCreated: (String) -> Unit) {
    val scope = rememberCoroutineScope()
    var title by remember { mutableStateOf("") }
    var description by remember { mutableStateOf("") }
    var membersRaw by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("新建群聊") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(
                    value = title,
                    onValueChange = { title = it },
                    label = { Text("群聊名称") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    value = description,
                    onValueChange = { description = it },
                    label = { Text("群简介（可选）") },
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    value = membersRaw,
                    onValueChange = { membersRaw = it },
                    label = { Text("初始成员用户名（逗号分隔，可选）") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                if (error != null) Text(error!!, color = MaterialTheme.colorScheme.error)
            }
        },
        confirmButton = {
            TextButton(
                enabled = !busy && title.isNotBlank(),
                onClick = {
                    val tok = appState.token.value ?: return@TextButton
                    busy = true
                    error = null
                    scope.launch {
                        try {
                            val members = membersRaw.split(",", "，", " ")
                                .map { it.trim().removePrefix("@") }
                                .filter { it.isNotEmpty() }
                            val chat = appState.api.createGroup(tok, title.trim(), description.trim(), "open", members)
                            appState.refreshConversations()
                            onCreated(chat.id)
                        } catch (e: Exception) {
                            error = e.message ?: "创建失败"
                        } finally {
                            busy = false
                        }
                    }
                },
            ) { Text("创建") }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("取消") } },
    )
}

@Composable
private fun JoinByInviteDialog(appState: AppState, onDismiss: () -> Unit, onJoined: (String) -> Unit) {
    val scope = rememberCoroutineScope()
    var rawInput by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("加入群聊") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(
                    value = rawInput,
                    onValueChange = { rawInput = it },
                    label = { Text("邀请链接或邀请码") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                if (error != null) Text(error!!, color = MaterialTheme.colorScheme.error)
            }
        },
        confirmButton = {
            TextButton(
                enabled = !busy && rawInput.isNotBlank(),
                onClick = {
                    val tok = appState.token.value ?: return@TextButton
                    val token = rawInput.trim().substringAfterLast("/joinchat/").substringBefore("?").trim()
                    busy = true
                    error = null
                    scope.launch {
                        try {
                            val res = appState.api.joinByInviteLink(tok, token)
                            appState.refreshConversations()
                            if (!res.chatId.isNullOrBlank()) {
                                onJoined(res.chatId)
                            } else {
                                appState.showToast("已提交加群申请")
                                onDismiss()
                            }
                        } catch (e: Exception) {
                            error = e.message ?: "加入失败"
                        } finally {
                            busy = false
                        }
                    }
                },
            ) { Text("加入") }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("取消") } },
    )
}

@Composable
private fun StartDirectChatDialog(appState: AppState, onDismiss: () -> Unit, onOpened: (String) -> Unit) {
    val scope = rememberCoroutineScope()
    var username by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("发起私聊") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(
                    value = username,
                    onValueChange = { username = it },
                    label = { Text("对方用户名（如 @alice）") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                if (error != null) Text(error!!, color = MaterialTheme.colorScheme.error)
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
                            val roomId = appState.api.openDirectChat(tok, user.id)
                            appState.refreshConversations()
                            onOpened(roomId)
                        } catch (e: Exception) {
                            error = e.message ?: "未找到该用户"
                        } finally {
                            busy = false
                        }
                    }
                },
            ) { Text("开始聊天") }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("取消") } },
    )
}
