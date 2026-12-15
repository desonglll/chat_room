package com.shinoda.chat.features.chat

import android.Manifest
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.rounded.AttachFile
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.EmojiEmotions
import androidx.compose.material.icons.rounded.Image
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.People
import androidx.compose.material.icons.rounded.PushPin
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material3.AssistChip
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import com.shinoda.chat.app.AppState
import com.shinoda.chat.core.DateFormatting
import com.shinoda.chat.core.NativeMediaSaver
import com.shinoda.chat.core.models.Attachment
import com.shinoda.chat.core.network.SocketConnectionState
import com.shinoda.chat.ui.components.AvatarView
import com.shinoda.chat.ui.theme.LocalEchoColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private val QuickEmojis = listOf(
    "😀", "😂", "🥰", "😎", "🤔", "😭", "😡", "👍", "👏", "🙏",
    "❤️", "🔥", "🎉", "✨", "🚀", "💯", "👌", "🤝", "☕️", "🌙",
    "😅", "🤩", "🥳", "😴", "🤯", "🫡", "🫶", "💪", "⚡", "🎯",
)

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun ChatScreen(
    appState: AppState,
    roomId: String,
    onBack: () -> Unit,
) {
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val scope = rememberCoroutineScope()
    val echo = LocalEchoColors.current

    val controller = remember(roomId) { ChatRoomController(context, roomId, appState) }
    DisposableEffect(controller) {
        onDispose { controller.dispose() }
    }

    val conversations by appState.conversations.collectAsState()
    val conv = remember(conversations, roomId) { conversations.firstOrNull { it.roomId == roomId } }
    val currentUser by appState.currentUser.collectAsState()
    val viewerId = currentUser?.id.orEmpty()
    val globalStatuses by appState.userStatuses.collectAsState()

    val messages by controller.messages.collectAsState()
    val connection by controller.connection.collectAsState()
    val chat by controller.chat.collectAsState()
    val onlineMembers by controller.onlineMembers.collectAsState()
    val roomStatuses by controller.roomStatuses.collectAsState()
    val readReceipts by controller.readReceipts.collectAsState()
    val pins by controller.pins.collectAsState()
    val lockStatus by controller.lockStatus.collectAsState()
    val typers by controller.typers.collectAsState()
    val replyTarget by controller.replyTarget.collectAsState()
    val editingMessage by controller.editingMessage.collectAsState()
    val uploadProgress by controller.uploadProgress.collectAsState()
    val loadingOlder by controller.loadingOlder.collectAsState()
    val hasMoreOlder by controller.hasMoreOlder.collectAsState()
    val insights by controller.insights.collectAsState()
    val assistResult by controller.composerAssist.collectAsState()
    val assistLoading by controller.assistLoading.collectAsState()
    val playback by appState.voiceManager.playback.collectAsState()
    val isRecording by appState.voiceManager.isRecording.collectAsState()
    val recordingElapsedMs by appState.voiceManager.recordingElapsedMs.collectAsState()

    var draft by remember(roomId) { mutableStateOf("") }
    var showEmojiPicker by remember { mutableStateOf(false) }
    var showAiStrip by remember { mutableStateOf(false) }
    var showAiAnalyst by remember { mutableStateOf(false) }
    var showPresenceSheet by remember { mutableStateOf(false) }
    var showInfoSheet by remember { mutableStateOf(false) }
    var readReceiptsMsgId by remember { mutableStateOf<String?>(null) }
    var forwardMsgId by remember { mutableStateOf<String?>(null) }
    var viewerPhoto by remember { mutableStateOf<Attachment?>(null) }
    var searchOpen by remember { mutableStateOf(false) }
    var searchQuery by remember { mutableStateOf("") }
    var receiptTick by remember { mutableIntStateOf(0) }

    LaunchedEffect(readReceipts) { receiptTick += 1 }

    // Sync editing text into draft when entering edit mode.
    LaunchedEffect(editingMessage?.id) {
        editingMessage?.let { draft = it.content }
    }

    // Debounce transient Connecting status by 700ms so fast handshakes never flash the header.
    var showConnecting by remember { mutableStateOf(false) }
    LaunchedEffect(connection) {
        if (connection is SocketConnectionState.Connecting) {
            delay(700)
            showConnecting = true
        } else {
            showConnecting = false
        }
    }

    val readSummaries = remember(messages, readReceipts, chat?.memberCount, viewerId) {
        controller.computeReadSummaries()
    }

    val listState = rememberLazyListState()
    LaunchedEffect(messages.size) {
        if (messages.isNotEmpty()) {
            val lastIdx = messages.lastIndex
            val nearBottom = listState.layoutInfo.visibleItemsInfo.lastOrNull()?.index?.let { it >= lastIdx - 3 } ?: true
            if (nearBottom || listState.firstVisibleItemIndex == 0) {
                listState.scrollToItem(lastIdx)
            }
        }
    }

    val photoPicker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) {
            scope.launch {
                val (bytes, name, mime) = readUriPayload(context, uri, "image/jpeg", "photo.jpg") ?: return@launch
                controller.uploadAttachment(bytes, name, mime)
            }
        }
    }

    val filePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) {
            scope.launch {
                val (bytes, name, mime) = readUriPayload(context, uri, "application/octet-stream", "file") ?: return@launch
                controller.uploadAttachment(bytes, name, mime, compressPhoto = false)
            }
        }
    }

    val micPermLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) appState.voiceManager.startRecording()
        else appState.showToast("需要麦克风权限才能发送语音")
    }

    val title = conv?.displayTitle ?: chat?.title?.ifBlank { "会话" } ?: "会话"
    val peerId = conv?.peer?.id
    val isGroup = conv?.isDirect == false && chat?.chatType != "private"
    val isLocked = lockStatus?.locked == true || conv?.locked == true

    val peerOnline = remember(peerId, globalStatuses, roomStatuses, onlineMembers) {
        peerId != null && (
            globalStatuses[peerId]?.isOnline == true ||
                roomStatuses[peerId]?.isOnline == true ||
                onlineMembers.any { it.userId == peerId }
            )
    }

    val onlineCount = remember(onlineMembers, roomStatuses) {
        (onlineMembers.map { it.userId } + roomStatuses.filterValues { it.isOnline }.keys).distinct().size
    }

    val subtitleText = when {
        isLocked -> "群聊已紧急锁定"
        connection is SocketConnectionState.Failed -> (connection as SocketConnectionState.Failed).reason
        connection is SocketConnectionState.Reconnecting -> "重新连接中…"
        connection is SocketConnectionState.Connecting && showConnecting -> "连接中…"
        typers.isNotEmpty() -> {
            val names = typers.values.map { it.username }.distinct().take(2).joinToString("、")
            "$names 正在输入…"
        }
        peerId != null -> if (peerOnline) "在线" else (roomStatuses[peerId] ?: globalStatuses[peerId])?.localizedText?.ifBlank { "离线" } ?: "离线"
        else -> "${chat?.memberCount ?: 0} 名成员 · $onlineCount 人在线"
    }

    val displayedMessages = remember(messages, searchOpen, searchQuery) {
        if (!searchOpen || searchQuery.isBlank()) messages
        else {
            val q = searchQuery.trim().lowercase()
            messages.filter { it.content.lowercase().contains(q) || it.sender.lowercase().contains(q) }
        }
    }

    Scaffold(
        containerColor = echo.chatCanvas,
        topBar = {
            TopAppBar(
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Rounded.ArrowBack, contentDescription = "返回")
                    }
                },
                title = {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.clickable { showInfoSheet = true },
                    ) {
                        AvatarView(
                            title = title,
                            avatarEmoji = conv?.avatarEmoji ?: chat?.avatarEmoji.orEmpty(),
                            size = 36.dp,
                            online = peerOnline,
                        )
                        Spacer(Modifier.width(10.dp))
                        Column(modifier = Modifier.weight(1f)) {
                            Text(title, fontWeight = FontWeight.SemiBold, fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(
                                text = subtitleText,
                                fontSize = 12.sp,
                                color = if (peerOnline || typers.isNotEmpty()) echo.brand else MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                },
                actions = {
                    if (!isLocked) {
                        IconButton(onClick = { showPresenceSheet = true }) {
                            Icon(Icons.Rounded.People, contentDescription = "实时在线成员")
                        }
                        IconButton(onClick = { showAiAnalyst = true }) {
                            Icon(Icons.Rounded.AutoAwesome, contentDescription = "AI 会话分析师")
                        }
                        IconButton(onClick = { searchOpen = !searchOpen; if (!searchOpen) searchQuery = "" }) {
                            Icon(Icons.Rounded.Search, contentDescription = "搜索消息")
                        }
                    }
                    IconButton(onClick = { showInfoSheet = true }) {
                        Icon(Icons.Rounded.Info, contentDescription = "会话详情")
                    }
                },
            )
        },
        bottomBar = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(MaterialTheme.colorScheme.surface)
                    .navigationBarsPadding()
                    .imePadding(),
            ) {
                if (uploadProgress != null) {
                    LinearProgressIndicator(progress = { uploadProgress!! }, modifier = Modifier.fillMaxWidth())
                }

                // Live typing preview bubble right above composer!
                if (typers.values.any { it.content.isNotBlank() }) {
                    Surface(
                        color = MaterialTheme.colorScheme.surfaceVariant,
                        shape = RoundedCornerShape(12.dp),
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 10.dp, vertical = 4.dp),
                    ) {
                        Column(modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp)) {
                            typers.values.filter { it.content.isNotBlank() }.forEach { t ->
                                Text(
                                    text = "${t.username} 正在输入：${t.content}▌",
                                    fontSize = 12.5.sp,
                                    color = echo.brand,
                                    maxLines = 3,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                }

                // AI Smart Composer Strip
                if (showAiStrip && !isLocked) {
                    Surface(
                        color = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.75f),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Column(modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp)) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                modifier = Modifier.horizontalScroll(rememberScrollState()),
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                AssistChip(onClick = { controller.requestComposerAssist("smart_reply", draft) }, label = { Text("智能回复") })
                                AssistChip(onClick = { controller.requestComposerAssist("topic_starters", draft) }, label = { Text("推荐话题") })
                                if (draft.isNotBlank()) {
                                    AssistChip(onClick = { controller.requestComposerAssist("rewrite", draft, "professional") }, label = { Text("更专业") })
                                    AssistChip(onClick = { controller.requestComposerAssist("rewrite", draft, "friendly") }, label = { Text("更友好") })
                                    AssistChip(onClick = { controller.requestComposerAssist("rewrite", draft, "concise") }, label = { Text("更精简") })
                                }
                                IconButton(onClick = { showAiStrip = false; controller.clearComposerAssist() }, modifier = Modifier.size(28.dp)) {
                                    Icon(Icons.Rounded.Close, null, modifier = Modifier.size(16.dp))
                                }
                            }
                            if (assistLoading) {
                                LinearProgressIndicator(modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp))
                            }
                            assistResult?.let { res ->
                                if (!res.rewrittenDraft.isNullOrBlank()) {
                                    AssistChip(
                                        onClick = {
                                            draft = res.rewrittenDraft
                                            controller.onDraftChanged(draft)
                                            controller.clearComposerAssist()
                                        },
                                        label = { Text("应用改写：${res.rewrittenDraft}", maxLines = 2) },
                                    )
                                }
                                if (res.suggestions.isNotEmpty()) {
                                    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                        res.suggestions.forEach { s ->
                                            AssistChip(
                                                onClick = {
                                                    draft = s
                                                    controller.onDraftChanged(draft)
                                                    controller.clearComposerAssist()
                                                },
                                                label = { Text(s, maxLines = 2) },
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Reply or Edit bar
                if (replyTarget != null || editingMessage != null) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier
                            .fillMaxWidth()
                            .background(MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.6f))
                            .padding(horizontal = 12.dp, vertical = 6.dp),
                    ) {
                        Box(Modifier.width(3.dp).height(28.dp).background(echo.brand, RoundedCornerShape(2.dp)))
                        Spacer(Modifier.width(8.dp))
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = if (editingMessage != null) "正在编辑消息" else "回复 ${replyTarget?.sender}",
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = echo.brand,
                            )
                            Text(
                                text = editingMessage?.content ?: replyTarget?.content?.ifBlank { "[附件]" }.orEmpty(),
                                fontSize = 12.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        IconButton(onClick = {
                            if (editingMessage != null) draft = ""
                            controller.clearComposerMode()
                        }) {
                            Icon(Icons.Rounded.Close, contentDescription = "取消")
                        }
                    }
                }

                HorizontalDivider(color = echo.subtleBorder, thickness = 0.5.dp)

                if (isLocked) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.Center,
                        modifier = Modifier.fillMaxWidth().padding(14.dp),
                    ) {
                        Icon(Icons.Rounded.Lock, null, tint = MaterialTheme.colorScheme.error, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("群聊已锁定，暂不可发送消息", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 13.sp)
                    }
                } else if (isRecording) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp),
                    ) {
                        TextButton(onClick = { appState.voiceManager.cancelRecording() }) { Text("取消") }
                        Spacer(Modifier.weight(1f))
                        Text(
                            text = "● 正在录音 ${DateFormatting.formatDurationMs(recordingElapsedMs)}",
                            color = echo.danger,
                            fontWeight = FontWeight.SemiBold,
                        )
                        Spacer(Modifier.weight(1f))
                        IconButton(
                            onClick = {
                                appState.voiceManager.stopRecording()?.let { controller.sendVoiceNote(it) }
                            },
                            modifier = Modifier.clip(CircleShape).background(echo.brand),
                        ) {
                            Icon(Icons.Rounded.Stop, contentDescription = "停止并发送", tint = androidx.compose.ui.graphics.Color.White)
                        }
                    }
                } else {
                    Row(
                        verticalAlignment = Alignment.Bottom,
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 6.dp),
                    ) {
                        IconButton(onClick = { showEmojiPicker = !showEmojiPicker }) {
                            Icon(Icons.Rounded.EmojiEmotions, contentDescription = "表情", tint = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        Box(
                            contentAlignment = Alignment.CenterStart,
                            modifier = Modifier
                                .weight(1f)
                                .clip(RoundedCornerShape(22.dp))
                                .background(MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.7f))
                                .padding(horizontal = 14.dp, vertical = 10.dp),
                        ) {
                            if (draft.isEmpty()) {
                                Text(
                                    text = if (editingMessage != null) "编辑消息…" else "发送消息…",
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    fontSize = 15.sp,
                                )
                            }
                            BasicTextField(
                                value = draft,
                                onValueChange = {
                                    draft = it
                                    controller.onDraftChanged(it)
                                },
                                textStyle = TextStyle(
                                    color = MaterialTheme.colorScheme.onSurface,
                                    fontSize = 15.sp,
                                    lineHeight = 20.sp,
                                ),
                                cursorBrush = SolidColor(echo.brand),
                                maxLines = 5,
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                        IconButton(onClick = {
                            showAiStrip = !showAiStrip
                            if (showAiStrip && assistResult == null) {
                                controller.requestComposerAssist("smart_reply", draft)
                            }
                        }) {
                            Icon(Icons.Rounded.AutoAwesome, contentDescription = "AI 建议", tint = if (showAiStrip) echo.brand else MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        if (draft.isBlank() && editingMessage == null) {
                            IconButton(onClick = {
                                photoPicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                            }) {
                                Icon(Icons.Rounded.Image, contentDescription = "图片", tint = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            IconButton(onClick = { filePicker.launch(arrayOf("*/*")) }) {
                                Icon(Icons.Rounded.AttachFile, contentDescription = "文件", tint = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            IconButton(onClick = {
                                val granted = ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
                                if (granted) appState.voiceManager.startRecording()
                                else micPermLauncher.launch(Manifest.permission.RECORD_AUDIO)
                            }) {
                                Icon(Icons.Rounded.Mic, contentDescription = "录音", tint = echo.brand)
                            }
                        } else {
                            IconButton(
                                onClick = {
                                    val textToSend = draft
                                    draft = ""
                                    controller.sendText(textToSend)
                                },
                                modifier = Modifier
                                    .padding(start = 2.dp)
                                    .size(40.dp)
                                    .clip(CircleShape)
                                    .background(echo.brand),
                            ) {
                                Icon(Icons.AutoMirrored.Rounded.Send, contentDescription = "发送", tint = androidx.compose.ui.graphics.Color.White, modifier = Modifier.size(20.dp))
                            }
                        }
                    }

                    if (showEmojiPicker) {
                        FlowRow(
                            modifier = Modifier
                                .fillMaxWidth()
                                .background(MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.4f))
                                .padding(horizontal = 12.dp, vertical = 10.dp),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            QuickEmojis.forEach { emoji ->
                                Text(
                                    text = emoji,
                                    fontSize = 24.sp,
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(8.dp))
                                        .clickable {
                                            draft += emoji
                                            controller.onDraftChanged(draft)
                                        }
                                        .padding(4.dp),
                                )
                            }
                        }
                    }
                }
            }
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding),
        ) {
            if (searchOpen) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(MaterialTheme.colorScheme.surface)
                        .padding(horizontal = 12.dp, vertical = 6.dp),
                ) {
                    BasicTextField(
                        value = searchQuery,
                        onValueChange = { searchQuery = it },
                        singleLine = true,
                        textStyle = TextStyle(color = MaterialTheme.colorScheme.onSurface, fontSize = 14.sp),
                        decorationBox = { inner ->
                            Box(
                                Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(10.dp))
                                    .background(MaterialTheme.colorScheme.surfaceVariant)
                                    .padding(horizontal = 12.dp, vertical = 8.dp),
                            ) {
                                if (searchQuery.isEmpty()) Text("在当前聊天中搜索…", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 14.sp)
                                inner()
                            }
                        },
                        modifier = Modifier.weight(1f),
                    )
                    TextButton(onClick = { searchOpen = false; searchQuery = "" }) { Text("关闭") }
                }
            }

            if (pins.isNotEmpty()) {
                val topPin = pins.first()
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(MaterialTheme.colorScheme.surface.copy(alpha = 0.94f))
                        .padding(horizontal = 12.dp, vertical = 7.dp),
                ) {
                    Icon(Icons.Rounded.PushPin, null, tint = echo.brand, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(
                        text = "${topPin.message.sender}: ${topPin.message.content.ifBlank { "[附件]" }}",
                        fontSize = 12.5.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                }
            }

            if (insights.isNotEmpty() && !isLocked) {
                val latest = insights.first()
                Surface(
                    color = MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.65f),
                    shape = RoundedCornerShape(12.dp),
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 10.dp, vertical = 6.dp),
                ) {
                    Column(modifier = Modifier.padding(10.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text("✨ ${latest.title}", fontWeight = FontWeight.SemiBold, fontSize = 13.sp, modifier = Modifier.weight(1f))
                            IconButton(onClick = { controller.dismissInsight(latest.id) }, modifier = Modifier.size(24.dp)) {
                                Icon(Icons.Rounded.Close, contentDescription = "关闭话题", modifier = Modifier.size(16.dp))
                            }
                        }
                        Text(latest.body, fontSize = 12.5.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        if (latest.suggestedPrompts.isNotEmpty()) {
                            Spacer(Modifier.height(4.dp))
                            Row(
                                modifier = Modifier.horizontalScroll(rememberScrollState()),
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                latest.suggestedPrompts.forEach { p ->
                                    AssistChip(
                                        onClick = {
                                            draft = p
                                            controller.onDraftChanged(p)
                                        },
                                        label = { Text(p, maxLines = 1) },
                                    )
                                }
                            }
                        }
                    }
                }
            }

            LazyColumn(
                state = listState,
                contentPadding = PaddingValues(vertical = 8.dp),
                modifier = Modifier.weight(1f).fillMaxWidth(),
            ) {
                if (hasMoreOlder && displayedMessages.size >= 40 && !searchOpen) {
                    item(key = "load-older") {
                        Box(Modifier.fillMaxWidth().padding(8.dp), contentAlignment = Alignment.Center) {
                            if (loadingOlder) {
                                CircularProgressIndicator(strokeWidth = 2.dp, modifier = Modifier.size(20.dp))
                            } else {
                                TextButton(onClick = { controller.loadOlderMessages() }) { Text("加载更早消息") }
                            }
                        }
                    }
                }

                itemsIndexed(displayedMessages, key = { _, m -> m.id }) { idx, msg ->
                    val prev = displayedMessages.getOrNull(idx - 1)
                    val next = displayedMessages.getOrNull(idx + 1)
                    val curDay = DateFormatting.dayKey(msg.createdAt)
                    val prevDay = prev?.let { DateFormatting.dayKey(it.createdAt) }
                    if (curDay.isNotEmpty() && curDay != prevDay) {
                        Box(Modifier.fillMaxWidth().padding(vertical = 8.dp), contentAlignment = Alignment.Center) {
                            Text(
                                text = DateFormatting.dayDivider(msg.createdAt),
                                fontSize = 11.5.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(999.dp))
                                    .background(MaterialTheme.colorScheme.surface.copy(alpha = 0.8f))
                                    .padding(horizontal = 10.dp, vertical = 3.dp),
                            )
                        }
                    }

                    val isOut = msg.senderId == viewerId
                    val showSender = isGroup && !isOut && (prev == null || prev.senderId != msg.senderId || curDay != prevDay)
                    val showAvatar = !isOut && (next == null || next.senderId != msg.senderId)

                    MessageBubbleRow(
                        message = msg,
                        isOutgoing = isOut,
                        showSender = showSender,
                        showAvatar = showAvatar,
                        viewerId = viewerId,
                        readSummary = readSummaries[msg.id],
                        playback = playback,
                        onCopy = {
                            clipboard.setText(AnnotatedString(msg.content))
                            appState.showToast("已复制")
                        },
                        onReply = { controller.startReply(msg) },
                        onEdit = { controller.startEdit(msg) },
                        onRecall = { controller.recallMessage(msg.id) },
                        onTogglePin = { controller.togglePin(msg) },
                        onForward = { forwardMsgId = msg.id },
                        onFavorite = { controller.saveToFavorites(msg.id) },
                        onReact = { emoji -> controller.toggleReaction(msg.id, emoji) },
                        onRetry = { controller.retryMessage(msg) },
                        onViewReadReceipts = { readReceiptsMsgId = msg.id },
                        onOpenImage = { att -> viewerPhoto = att },
                        onDownloadFile = { att ->
                            scope.launch {
                                try {
                                    val file = withContext(Dispatchers.IO) {
                                        NativeMediaSaver.downloadToCache(
                                            context,
                                            att.originalAbsoluteUrl,
                                            att.fileName.ifBlank { "attachment" },
                                            appState.token.value,
                                        )
                                    }
                                    NativeMediaSaver.shareCachedFile(context, file, att.mimeType)
                                } catch (e: Exception) {
                                    appState.showToast("下载失败：${e.message}")
                                }
                            }
                        },
                        onToggleVoice = {
                            val url = msg.attachment?.originalAbsoluteUrl ?: return@MessageBubbleRow
                            appState.voiceManager.togglePlayback(msg.id, url, appState.token.value) {
                                val tok = appState.token.value
                                if (!tok.isNullOrBlank() && msg.voice?.listened == false) {
                                    scope.launch { appState.api.markVoiceListened(tok, msg.id) }
                                }
                            }
                        },
                    )
                }
            }
        }
    }

    readReceiptsMsgId?.let { mid ->
        ReadReceiptsBottomSheet(
            appState = appState,
            roomId = roomId,
            messageId = mid,
            receiptTick = receiptTick,
            onDismiss = { readReceiptsMsgId = null },
        )
    }

    if (showPresenceSheet) {
        RoomPresenceBottomSheet(appState = appState, roomId = roomId, onDismiss = { showPresenceSheet = false })
    }

    if (showAiAnalyst) {
        AIAnalystBottomSheet(
            appState = appState,
            roomId = roomId,
            onFillComposer = { text ->
                draft = text
                controller.onDraftChanged(text)
            },
            onDismiss = { showAiAnalyst = false },
        )
    }

    if (showInfoSheet) {
        ChatInfoBottomSheet(
            appState = appState,
            roomId = roomId,
            chat = chat,
            lockStatus = lockStatus,
            onLockChanged = { /* updated via WS/conversations */ },
            onLeftOrDeleted = onBack,
            onDismiss = { showInfoSheet = false },
        )
    }

    forwardMsgId?.let { mid ->
        ForwardBottomSheet(appState = appState, messageId = mid, onDismiss = { forwardMsgId = null })
    }

    viewerPhoto?.let { att ->
        PhotoViewerDialog(
            attachment = att,
            authToken = appState.token.value,
            onToast = { appState.showToast(it) },
            onDismiss = { viewerPhoto = null },
        )
    }
}

private suspend fun readUriPayload(
    context: android.content.Context,
    uri: Uri,
    fallbackMime: String,
    fallbackName: String,
): Triple<ByteArray, String, String>? = withContext(Dispatchers.IO) {
    val resolver = context.contentResolver
    val mime = resolver.getType(uri) ?: fallbackMime
    var name = fallbackName
    resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
        if (cursor.moveToFirst()) {
            val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (idx >= 0) cursor.getString(idx)?.takeIf { it.isNotBlank() }?.let { name = it }
        }
    }
    val bytes = resolver.openInputStream(uri)?.use { it.readBytes() } ?: return@withContext null
    Triple(bytes, name, mime)
}
