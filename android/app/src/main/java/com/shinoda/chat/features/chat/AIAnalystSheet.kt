package com.shinoda.chat.features.chat

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AssistChip
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Tab
import androidx.compose.material3.TabRow
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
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
import com.shinoda.chat.core.models.ChatAIInsight
import com.shinoda.chat.core.models.ChatAnalysisSnapshot
import com.shinoda.chat.core.models.HybridAskResponse
import com.shinoda.chat.core.network.askChatAI
import com.shinoda.chat.core.network.generateChatInsight
import com.shinoda.chat.core.network.getChatAnalysis
import com.shinoda.chat.core.network.listChatInsights
import com.shinoda.chat.core.network.refreshChatAnalysis
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun AIAnalystBottomSheet(
    appState: AppState,
    roomId: String,
    onFillComposer: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    var tabIndex by remember { mutableIntStateOf(0) }
    var analysis by remember { mutableStateOf<ChatAnalysisSnapshot?>(null) }
    var loadingAnalysis by remember { mutableStateOf(false) }
    var question by remember { mutableStateOf("") }
    var askHistory by remember { mutableStateOf<List<Pair<String, HybridAskResponse>>>(emptyList()) }
    var asking by remember { mutableStateOf(false) }
    var insights by remember { mutableStateOf<List<ChatAIInsight>>(emptyList()) }
    var generatingInsight by remember { mutableStateOf(false) }
    var errorText by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(roomId) {
        val tok = appState.token.value ?: return@LaunchedEffect
        runCatching { appState.api.getChatAnalysis(tok, roomId) }.getOrNull()?.let { analysis = it }
        runCatching { appState.api.listChatInsights(tok, roomId) }.getOrNull()?.let { insights = it }
    }

    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 380.dp, max = 620.dp)
                .padding(horizontal = 16.dp),
        ) {
            Text("✨ AI 会话分析师", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
            Spacer(Modifier.height(8.dp))
            TabRow(selectedTabIndex = tabIndex) {
                Tab(selected = tabIndex == 0, onClick = { tabIndex = 0 }, text = { Text("全局分析") })
                Tab(selected = tabIndex == 1, onClick = { tabIndex = 1 }, text = { Text("智能问答") })
                Tab(selected = tabIndex == 2, onClick = { tabIndex = 2 }, text = { Text("主动话题") })
            }
            Spacer(Modifier.height(10.dp))

            if (!errorText.isNullOrBlank()) {
                Text(errorText!!, color = MaterialTheme.colorScheme.error, fontSize = 12.sp)
                Spacer(Modifier.height(6.dp))
            }

            when (tabIndex) {
                0 -> {
                    Button(
                        enabled = !loadingAnalysis,
                        onClick = {
                            val tok = appState.token.value ?: return@Button
                            loadingAnalysis = true
                            errorText = null
                            scope.launch {
                                try {
                                    analysis = appState.api.refreshChatAnalysis(tok, roomId)
                                } catch (e: Exception) {
                                    errorText = e.message ?: "分析失败，请确认后台已配置 AI 网关"
                                } finally {
                                    loadingAnalysis = false
                                }
                            }
                        },
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Text(if (loadingAnalysis) "正在增量分析会话…" else "立即生成 / 刷新 AI 会话分析")
                    }
                    Spacer(Modifier.height(10.dp))
                    val snap = analysis
                    if (snap == null) {
                        Box(Modifier.fillMaxWidth().height(120.dp), contentAlignment = Alignment.Center) {
                            Text("点击上方按钮，由 AI 对整个会话生成摘要、主题、决策与待办", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 13.sp)
                        }
                    } else {
                        LazyColumn(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            item {
                                AiCard("核心摘要（${snap.messageCountAnalyzed} 条消息 · ${snap.moodLabel}）") {
                                    Text(snap.summary, fontSize = 13.5.sp)
                                }
                            }
                            if (snap.topics.isNotEmpty()) {
                                item {
                                    AiCard("活跃主题") {
                                        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                            snap.topics.forEach { t ->
                                                AssistChip(
                                                    onClick = { onFillComposer("关于「${t.topic}」，我觉得"); onDismiss() },
                                                    label = { Text(t.topic) },
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                            if (snap.decisions.isNotEmpty()) {
                                item {
                                    AiCard("已达成决策 (${snap.decisions.size})") {
                                        snap.decisions.forEach { d ->
                                            Text("• ${d.title}：${d.detail}", fontSize = 13.sp)
                                        }
                                    }
                                }
                            }
                            if (snap.openQuestions.isNotEmpty()) {
                                item {
                                    AiCard("未决问题（点击可回复）") {
                                        snap.openQuestions.forEach { q ->
                                            Text(
                                                text = "? ${q.question}（${q.askedBy}）",
                                                fontSize = 13.sp,
                                                color = MaterialTheme.colorScheme.primary,
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .clickable { onFillComposer("回复「${q.question}」："); onDismiss() }
                                                    .padding(vertical = 3.dp),
                                            )
                                        }
                                    }
                                }
                            }
                            if (snap.actionItems.isNotEmpty()) {
                                item {
                                    AiCard("待办事项 (${snap.actionItems.size})") {
                                        snap.actionItems.forEach { a ->
                                            Text("☐ [${a.urgency}] ${a.title}（${a.assignee}）", fontSize = 13.sp)
                                        }
                                    }
                                }
                            }
                            item { Spacer(Modifier.height(20.dp)) }
                        }
                    }
                }

                1 -> {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        OutlinedTextField(
                            value = question,
                            onValueChange = { question = it },
                            placeholder = { Text("向 AI 提问关于本会话的任何问题…") },
                            singleLine = true,
                            modifier = Modifier.weight(1f),
                        )
                        Spacer(Modifier.width(8.dp))
                        Button(
                            enabled = !asking && question.isNotBlank(),
                            onClick = {
                                val tok = appState.token.value ?: return@Button
                                val q = question.trim()
                                asking = true
                                errorText = null
                                scope.launch {
                                    try {
                                        val res = appState.api.askChatAI(tok, roomId, q)
                                        askHistory = listOf(q to res) + askHistory
                                        question = ""
                                    } catch (e: Exception) {
                                        errorText = e.message ?: "问答失败"
                                    } finally {
                                        asking = false
                                    }
                                }
                            },
                        ) { Text(if (asking) "…" else "提问") }
                    }
                    Spacer(Modifier.height(10.dp))
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        items(askHistory) { (q, res) ->
                            AiCard("Q: $q") {
                                Text(res.answer, fontSize = 13.5.sp)
                                if (res.citations.isNotEmpty()) {
                                    Spacer(Modifier.height(6.dp))
                                    Text(
                                        "引用证据 (${res.citations.size}) · ${res.retrievalMode}",
                                        fontSize = 11.5.sp,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                    res.citations.take(4).forEach { c ->
                                        Text("  [${c.label}] ${c.sender}: ${c.snippet}", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                }
                            }
                        }
                        item { Spacer(Modifier.height(20.dp)) }
                    }
                }

                else -> {
                    Button(
                        enabled = !generatingInsight,
                        onClick = {
                            val tok = appState.token.value ?: return@Button
                            generatingInsight = true
                            errorText = null
                            scope.launch {
                                try {
                                    val ins = appState.api.generateChatInsight(tok, roomId)
                                    insights = listOf(ins) + insights.filterNot { it.id == ins.id }
                                } catch (e: Exception) {
                                    errorText = e.message ?: "生成话题失败"
                                } finally {
                                    generatingInsight = false
                                }
                            }
                        },
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        if (generatingInsight) CircularProgressIndicator(strokeWidth = 2.dp, modifier = Modifier.height(18.dp))
                        else Text("✨ 生成主动话题与讨论建议")
                    }
                    Spacer(Modifier.height(10.dp))
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        items(insights, key = { it.id }) { ins ->
                            AiCard("✨ ${ins.title}") {
                                Text(ins.body, fontSize = 13.5.sp)
                                if (ins.suggestedPrompts.isNotEmpty()) {
                                    Spacer(Modifier.height(6.dp))
                                    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                        ins.suggestedPrompts.forEach { p ->
                                            AssistChip(
                                                onClick = { onFillComposer(p); onDismiss() },
                                                label = { Text(p, maxLines = 1) },
                                            )
                                        }
                                    }
                                }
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
private fun AiCard(title: String, content: @Composable () -> Unit) {
    Surface(
        color = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.6f),
        shape = RoundedCornerShape(14.dp),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(title, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, color = MaterialTheme.colorScheme.primary)
            content()
        }
    }
}
