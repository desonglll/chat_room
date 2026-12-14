//! Domain models for EchoChat AI Intelligence:
//! rolling hierarchical memory, Hybrid RAG Q&A, proactive insights, and smart composer assist.

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use utoipa::ToSchema;
use uuid::Uuid;

use crate::ai::AiRuntimeStatus;

#[derive(Debug, Clone, Serialize, Deserialize, ToSchema)]
pub struct ChatTopicItem {
    pub topic: String,
    #[serde(default = "default_weight")]
    pub weight: f64,
    #[serde(default)]
    pub summary: String,
}

fn default_weight() -> f64 {
    0.5
}

#[derive(Debug, Clone, Serialize, Deserialize, ToSchema)]
pub struct ChatDecisionItem {
    pub title: String,
    #[serde(default)]
    pub detail: String,
    #[serde(default)]
    pub source_message_ids: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, ToSchema)]
pub struct ChatOpenQuestionItem {
    pub question: String,
    #[serde(default)]
    pub asked_by: String,
    #[serde(default)]
    pub source_message_id: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, ToSchema)]
pub struct ChatActionItem {
    pub title: String,
    #[serde(default)]
    pub assignee: String,
    #[serde(default = "default_urgency")]
    pub urgency: String,
    #[serde(default)]
    pub source_message_id: Option<String>,
}

fn default_urgency() -> String {
    "medium".into()
}

#[derive(Debug, Clone, Serialize, Deserialize, ToSchema)]
pub struct ChatAnalysisSnapshot {
    pub room_id: Uuid,
    pub summary: String,
    pub topics: Vec<ChatTopicItem>,
    pub decisions: Vec<ChatDecisionItem>,
    pub open_questions: Vec<ChatOpenQuestionItem>,
    pub action_items: Vec<ChatActionItem>,
    pub mood_label: String,
    pub mood_summary: String,
    pub through_message_id: Option<Uuid>,
    pub message_count_analyzed: i64,
    pub model_used: String,
    pub updated_at: DateTime<Utc>,
    pub is_stale: bool,
    pub new_messages_since: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize, ToSchema)]
pub struct ChatAiInsightView {
    pub id: Uuid,
    pub room_id: Uuid,
    pub kind: String,
    pub title: String,
    pub body: String,
    pub suggested_prompts: Vec<String>,
    pub source_message_ids: Vec<String>,
    pub confidence: f64,
    pub status: String,
    pub triggered_by: String,
    pub created_at: DateTime<Utc>,
}

#[derive(Debug, Deserialize, ToSchema)]
pub struct HybridAskRequest {
    pub question: String,
    #[serde(default)]
    pub top_k: Option<usize>,
}

#[derive(Debug, Clone, Serialize, Deserialize, ToSchema)]
pub struct HybridAskCitation {
    pub label: String,
    pub message_id: Uuid,
    pub sender: String,
    pub snippet: String,
    pub created_at: DateTime<Utc>,
    pub score: f64,
}

#[derive(Debug, Serialize, ToSchema)]
pub struct HybridAskResponse {
    pub answer: String,
    pub citations: Vec<HybridAskCitation>,
    pub retrieval_mode: String,
    pub memory_used: bool,
    pub model_used: String,
    pub latency_ms: u64,
}

#[derive(Debug, Deserialize, ToSchema)]
pub struct ComposerAssistRequest {
    #[serde(default = "default_assist_mode")]
    pub mode: String, // "smart_reply" | "rewrite" | "topic_starters"
    #[serde(default)]
    pub draft: String,
    #[serde(default)]
    pub tone: String, // "professional" | "friendly" | "concise" | "expand" | "translate_en" | "translate_zh"
    #[serde(default)]
    pub reply_to_message_id: Option<Uuid>,
}

fn default_assist_mode() -> String {
    "smart_reply".into()
}

#[derive(Debug, Serialize, ToSchema)]
pub struct ComposerAssistResponse {
    pub mode: String,
    pub suggestions: Vec<String>,
    pub rewritten_draft: Option<String>,
    pub rationale: String,
    pub model_used: String,
    pub latency_ms: u64,
}

#[derive(Debug, Serialize, ToSchema)]
pub struct ChatAiStatusResponse {
    pub enabled: bool,
    pub status: AiRuntimeStatus,
    pub policy_mode: String,
    pub proactive_enabled: bool,
    pub composer_assist_enabled: bool,
    pub active_insights_count: i64,
    pub has_analysis: bool,
}

/// Robustly extract a JSON object from LLM text (handles markdown ```json fences or extra prose).
pub(crate) fn extract_json_object<T: serde::de::DeserializeOwned>(raw: &str) -> anyhow::Result<T> {
    let trimmed = raw.trim();
    if let Ok(parsed) = serde_json::from_str::<T>(trimmed) {
        return Ok(parsed);
    }
    let without_fence = trimmed
        .strip_prefix("```json")
        .or_else(|| trimmed.strip_prefix("```"))
        .map(|s| s.trim())
        .and_then(|s| s.strip_suffix("```"))
        .map(str::trim)
        .unwrap_or(trimmed);
    if let Ok(parsed) = serde_json::from_str::<T>(without_fence) {
        return Ok(parsed);
    }
    if let (Some(start), Some(end)) = (without_fence.find('{'), without_fence.rfind('}')) {
        if start < end {
            return Ok(serde_json::from_str::<T>(&without_fence[start..=end])?);
        }
    }
    anyhow::bail!("failed to parse JSON object from AI output")
}
