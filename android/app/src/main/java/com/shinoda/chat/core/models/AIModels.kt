package com.shinoda.chat.core.models

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
data class ChatTopicItem(
    val topic: String,
    val weight: Double = 0.0,
    val summary: String = "",
)

@Serializable
data class ChatDecisionItem(
    val title: String,
    val detail: String = "",
    @SerialName("source_message_ids") val sourceMessageIds: List<String> = emptyList(),
)

@Serializable
data class ChatOpenQuestionItem(
    val question: String,
    @SerialName("asked_by") val askedBy: String = "",
    @SerialName("source_message_id") val sourceMessageId: String? = null,
)

@Serializable
data class ChatActionItem(
    val title: String,
    val assignee: String = "",
    val urgency: String = "normal",
    @SerialName("source_message_id") val sourceMessageId: String? = null,
)

@Serializable
data class ChatAnalysisSnapshot(
    @SerialName("room_id") val roomId: String,
    val summary: String = "",
    val topics: List<ChatTopicItem> = emptyList(),
    val decisions: List<ChatDecisionItem> = emptyList(),
    @SerialName("open_questions") val openQuestions: List<ChatOpenQuestionItem> = emptyList(),
    @SerialName("action_items") val actionItems: List<ChatActionItem> = emptyList(),
    @SerialName("mood_label") val moodLabel: String = "",
    @SerialName("mood_summary") val moodSummary: String = "",
    @SerialName("message_count_analyzed") val messageCountAnalyzed: Int = 0,
    @SerialName("model_used") val modelUsed: String = "",
    @SerialName("updated_at") val updatedAt: String = "",
    @SerialName("is_stale") val isStale: Boolean = false,
    @SerialName("new_messages_since") val newMessagesSince: Int = 0,
)

@Serializable
data class ChatAIInsight(
    val id: String,
    @SerialName("room_id") val roomId: String,
    val kind: String = "topic",
    val title: String = "",
    val body: String = "",
    @SerialName("suggested_prompts") val suggestedPrompts: List<String> = emptyList(),
    @SerialName("source_message_ids") val sourceMessageIds: List<String> = emptyList(),
    val confidence: Double = 0.0,
    val status: String = "active",
    @SerialName("triggered_by") val triggeredBy: String = "",
    @SerialName("created_at") val createdAt: String = "",
)

@Serializable
data class HybridAskCitation(
    val label: String = "",
    @SerialName("message_id") val messageId: String,
    val sender: String = "",
    val snippet: String = "",
    @SerialName("created_at") val createdAt: String = "",
    val score: Double = 0.0,
)

@Serializable
data class HybridAskResponse(
    val answer: String = "",
    val citations: List<HybridAskCitation> = emptyList(),
    @SerialName("retrieval_mode") val retrievalMode: String = "",
    @SerialName("memory_used") val memoryUsed: Boolean = false,
    @SerialName("model_used") val modelUsed: String = "",
    @SerialName("latency_ms") val latencyMs: Int = 0,
)

@Serializable
data class ComposerAssistResponse(
    val mode: String = "",
    val suggestions: List<String> = emptyList(),
    @SerialName("rewritten_draft") val rewrittenDraft: String? = null,
    val rationale: String = "",
    @SerialName("model_used") val modelUsed: String = "",
    @SerialName("latency_ms") val latencyMs: Int = 0,
)
