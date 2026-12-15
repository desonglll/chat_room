package com.shinoda.chat.features.saved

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
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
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
import com.shinoda.chat.core.DateFormatting
import com.shinoda.chat.core.models.FavoriteItem
import com.shinoda.chat.core.network.addFavoriteNote
import com.shinoda.chat.core.network.listFavorites
import com.shinoda.chat.core.network.removeFavorite
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SavedMessagesScreen(appState: AppState) {
    val scope = rememberCoroutineScope()
    var items by remember { mutableStateOf<List<FavoriteItem>>(emptyList()) }
    var noteText by remember { mutableStateOf("") }

    LaunchedEffect(Unit) {
        val tok = appState.token.value ?: return@LaunchedEffect
        runCatching { appState.api.listFavorites(tok) }.getOrNull()?.let { items = it }
    }

    Scaffold(
        topBar = {
            TopAppBar(title = { Text("收藏夹", fontWeight = FontWeight.Bold) })
        },
        bottomBar = {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp, vertical = 8.dp),
            ) {
                OutlinedTextField(
                    value = noteText,
                    onValueChange = { noteText = it },
                    placeholder = { Text("记录一条私人备忘…") },
                    singleLine = true,
                    shape = RoundedCornerShape(14.dp),
                    modifier = Modifier.weight(1f),
                )
                Spacer(Modifier.width(8.dp))
                IconButton(
                    enabled = noteText.isNotBlank(),
                    onClick = {
                        val tok = appState.token.value ?: return@IconButton
                        val content = noteText.trim()
                        noteText = ""
                        scope.launch {
                            runCatching {
                                val created = appState.api.addFavoriteNote(tok, content)
                                items = listOf(created) + items
                            }.onFailure { appState.showToast("保存失败：${it.message}") }
                        }
                    },
                ) {
                    Icon(Icons.AutoMirrored.Rounded.Send, contentDescription = "保存备忘", tint = MaterialTheme.colorScheme.primary)
                }
            }
        },
    ) { padding ->
        if (items.isEmpty()) {
            Box(Modifier.fillMaxSize().padding(padding), contentAlignment = Alignment.Center) {
                Text("暂无收藏内容，长按消息可收藏或直接在下方记录备忘", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 13.5.sp)
            }
        } else {
            LazyColumn(
                modifier = Modifier.fillMaxSize().padding(padding).padding(horizontal = 12.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                items(items, key = { it.id }) { fav ->
                    Surface(
                        color = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.55f),
                        shape = RoundedCornerShape(14.dp),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Column(modifier = Modifier.padding(12.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(
                                    text = if (fav.sourceRoomName.isNotBlank()) "${fav.sourceSender} · ${fav.sourceRoomName}" else "个人备忘",
                                    fontSize = 12.sp,
                                    color = MaterialTheme.colorScheme.primary,
                                    fontWeight = FontWeight.Medium,
                                    modifier = Modifier.weight(1f),
                                )
                                Text(DateFormatting.chatListTime(fav.createdAt), fontSize = 11.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                IconButton(
                                    onClick = {
                                        val tok = appState.token.value ?: return@IconButton
                                        scope.launch {
                                            runCatching {
                                                appState.api.removeFavorite(tok, fav.id)
                                                items = items.filterNot { it.id == fav.id }
                                            }
                                        }
                                    },
                                ) {
                                    Icon(Icons.Rounded.Delete, contentDescription = "删除收藏", tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                            if (fav.content.isNotBlank()) {
                                Text(fav.content, fontSize = 14.5.sp)
                            } else if (fav.attachment != null) {
                                Text("[附件] ${fav.attachment.fileName}", fontSize = 14.sp)
                            }
                        }
                    }
                }
                item { Spacer(Modifier.height(12.dp)) }
            }
        }
    }
}
