//! Rolling Hierarchical Conversation Memory Engine:
//! Incrementally consolidates full chat / 1:1 DM history into structured snapshots
//! (summary, active topics, decisions, open questions, action items, mood/health signal).

use std::time::Instant;

use chrono::{DateTime, Utc};
use serde::Deserialize;
use sqlx::FromRow;
use uuid::Uuid;

use super::hybrid_rag::{fetch_room_messages, RoomMsgRow};
use super::models::{
    extract_json_object, ChatActionItem, ChatAnalysisSnapshot, ChatDecisionItem,
    ChatOpenQuestionItem, ChatTopicItem,
};
use crate::state::{with_pool, AppState};

#[derive(FromRow)]
struct SnapshotRow {
    room_id: Uuid,
    summary: String,
    topics_json: String,
    decisions_json: String,
    open_questions_json: String,
    action_items_json: String,
    mood_label: String,
    mood_summary: String,
    through_message_id: Option<Uuid>,
    message_count_analyzed: i64,
    model_used: String,
    updated_at: DateTime<Utc>,
}

#[derive(Deserialize)]
struct LlmAnalysisPayload {
    #[serde(default)]
    summary: String,
    #[serde(default)]
    topics: Vec<ChatTopicItem>,
    #[serde(default)]
    decisions: Vec<ChatDecisionItem>,
    #[serde(default)]
    open_questions: Vec<ChatOpenQuestionItem>,
    #[serde(default)]
    action_items: Vec<ChatActionItem>,
    #[serde(default = "default_mood")]
    mood_label: String,
    #[serde(default)]
    mood_summary: String,
}

fn default_mood() -> String {
    "neutral".into()
}

pub(crate) async fn load_memory_snapshot(
    state: &AppState,
    room_id: Uuid,
) -> Result<Option<ChatAnalysisSnapshot>, sqlx::Error> {
    let row: Option<SnapshotRow> = with_pool!(state, |pool| {
        sqlx::query_as(
            "SELECT room_id, summary, topics_json, decisions_json, open_questions_json, \
             action_items_json, mood_label, mood_summary, through_message_id, \
             CAST(message_count_analyzed AS BIGINT) AS message_count_analyzed, \
             model_used, updated_at \
             FROM chat_memory_snapshots WHERE room_id = $1",
        )
        .bind(room_id)
        .fetch_optional(pool)
        .await
    })?;
    let Some(row) = row else {
        return Ok(None);
    };

    let new_messages_since = count_messages_after(state, room_id, row.through_message_id).await?;
    Ok(Some(ChatAnalysisSnapshot {
        room_id: row.room_id,
        summary: row.summary,
        topics: serde_json::from_str(&row.topics_json).unwrap_or_default(),
        decisions: serde_json::from_str(&row.decisions_json).unwrap_or_default(),
        open_questions: serde_json::from_str(&row.open_questions_json).unwrap_or_default(),
        action_items: serde_json::from_str(&row.action_items_json).unwrap_or_default(),
        mood_label: row.mood_label,
        mood_summary: row.mood_summary,
        through_message_id: row.through_message_id,
        message_count_analyzed: row.message_count_analyzed,
        model_used: row.model_used,
        updated_at: row.updated_at,
        is_stale: new_messages_since >= 5,
        new_messages_since,
    }))
}

async fn count_messages_after(
    state: &AppState,
    room_id: Uuid,
    after_id: Option<Uuid>,
) -> Result<i64, sqlx::Error> {
    with_pool!(state, |pool| {
        if let Some(mid) = after_id {
            sqlx::query_scalar(
                "SELECT CAST(COUNT(*) AS BIGINT) FROM messages \
                 WHERE room_id = $1 AND recalled_at IS NULL AND TRIM(content) <> '' \
                   AND created_at > COALESCE((SELECT created_at FROM messages WHERE id = $2), '1970-01-01T00:00:00Z')",
            )
            .bind(room_id)
            .bind(mid)
            .fetch_one(pool)
            .await
        } else {
            sqlx::query_scalar(
                "SELECT CAST(COUNT(*) AS BIGINT) FROM messages \
                 WHERE room_id = $1 AND recalled_at IS NULL AND TRIM(content) <> ''",
            )
            .bind(room_id)
            .fetch_one(pool)
            .await
        }
    })
}

pub(crate) async fn refresh_chat_analysis(
    state: &AppState,
    user_id: Uuid,
    room_id: Uuid,
    room_title: &str,
    chat_type: &str,
) -> Result<ChatAnalysisSnapshot, String> {
    let gw = state.ai_gateway_snapshot();
    let assistant = gw
        .assistant
        .ok_or_else(|| "AI 网关未启用或未配置 API Key".to_string())?;
    let started = Instant::now();

    let prev = load_memory_snapshot(state, room_id).await.ok().flatten();
    let all_recent = fetch_room_messages(state, room_id, 150)
        .await
        .map_err(|e| format!("读取聊天记录失败: {e}"))?;

    if all_recent.is_empty() {
        return Err("当前会话暂无可分析的消息".into());
    }

    // Incremental slice if watermark exists and is in window; else full recent window.
    let delta: &[RoomMsgRow] = match prev.as_ref().and_then(|p| p.through_message_id) {
        Some(watermark) => match all_recent.iter().position(|m| m.id == watermark) {
            Some(pos) if pos + 1 < all_recent.len() => &all_recent[pos + 1..],
            _ => &all_recent[..],
        },
        None => &all_recent[..],
    };

    let transcript = format_transcript(delta);
    let prior_memory = prev
        .as_ref()
        .map(|p| {
            format!(
                "【既有滚动记忆（请与增量消息融合更新，保留仍有效的历史决策与未决问题）】\n\
                 旧摘要: {}\n旧决策数: {}\n旧未决问题数: {}\n\n",
                p.summary,
                p.decisions.len(),
                p.open_questions.len()
            )
        })
        .unwrap_or_default();

    let chat_kind_label = if chat_type == "direct" {
        "双人私聊"
    } else {
        "群组讨论"
    };
    let system_prompt = format!(
        "你是 EchoChat 首席对话分析引擎，负责对{chat_kind_label}「{room_title}」执行滚动分层记忆提炼。\n\
         必须且只能返回一个合法 JSON 对象（不要输出任何 Markdown 解释），结构如下：\n\
         {{\n\
           \"summary\": \"120~240字精炼总结当前整体进展与核心语境\",\n\
           \"topics\": [{{\"topic\": \"主题名\", \"weight\": 0.9, \"summary\": \"一句话进展\"}}],\n\
           \"decisions\": [{{\"title\": \"已达成决策\", \"detail\": \"细节\", \"source_message_ids\": [\"消息UUID\"]}}],\n\
           \"open_questions\": [{{\"question\": \"尚未解决的问题\", \"asked_by\": \"提问者\", \"source_message_id\": \"消息UUID\"}}],\n\
           \"action_items\": [{{\"title\": \"可执行待办\", \"assignee\": \"负责人或待认领\", \"urgency\": \"high|medium|low\", \"source_message_id\": \"消息UUID\"}}],\n\
           \"mood_label\": \"collaborative|energetic|focused|tense|casual|quiet|neutral\",\n\
           \"mood_summary\": \"一句话描述当前沟通氛围与互动节奏\"\n\
         }}\n\
         约束：topics 最多 6 项，decisions/open_questions/action_items 各最多 6 项，所有内容使用简体中文且严格基于真实消息。\n{}",
        gw.settings.system_prompt_extra
    );
    let user_prompt = format!("{prior_memory}【最新消息记录】\n{transcript}");

    let model_name = assistant.active_model_name(false).to_owned();
    let llm_result = assistant.complete_text(&system_prompt, &user_prompt, false).await;
    let latency_ms = started.elapsed().as_millis() as u64;

    let (raw_text, usage) = match llm_result {
        Ok(res) => res,
        Err(err) => {
            state
                .record_direct_ai_usage(
                    Some(user_id),
                    Some(room_id),
                    "memory_analysis",
                    &gw.settings.provider,
                    &model_name,
                    "failed",
                    0,
                    0,
                    latency_ms as i64,
                )
                .await;
            return Err(format!("AI 分析请求失败: {err}"));
        }
    };

    let parsed: LlmAnalysisPayload = extract_json_object(&raw_text)
        .map_err(|err| format!("解析 AI 分析结构失败: {err}"))?;

    let through_id = all_recent.last().map(|m| m.id);
    let total_analyzed = prev
        .as_ref()
        .map(|p| p.message_count_analyzed + delta.len() as i64)
        .unwrap_or(all_recent.len() as i64);
    let now = Utc::now();

    let topics_json = serde_json::to_string(&parsed.topics).unwrap_or_else(|_| "[]".into());
    let decisions_json = serde_json::to_string(&parsed.decisions).unwrap_or_else(|_| "[]".into());
    let questions_json =
        serde_json::to_string(&parsed.open_questions).unwrap_or_else(|_| "[]".into());
    let actions_json = serde_json::to_string(&parsed.action_items).unwrap_or_else(|_| "[]".into());

    with_pool!(state, |pool| {
        sqlx::query(
            "INSERT INTO chat_memory_snapshots \
             (room_id, summary, topics_json, decisions_json, open_questions_json, \
              action_items_json, mood_label, mood_summary, through_message_id, \
              message_count_analyzed, model_used, updated_at) \
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12) \
             ON CONFLICT (room_id) DO UPDATE SET \
              summary = EXCLUDED.summary, topics_json = EXCLUDED.topics_json, \
              decisions_json = EXCLUDED.decisions_json, \
              open_questions_json = EXCLUDED.open_questions_json, \
              action_items_json = EXCLUDED.action_items_json, \
              mood_label = EXCLUDED.mood_label, mood_summary = EXCLUDED.mood_summary, \
              through_message_id = EXCLUDED.through_message_id, \
              message_count_analyzed = EXCLUDED.message_count_analyzed, \
              model_used = EXCLUDED.model_used, updated_at = EXCLUDED.updated_at",
        )
        .bind(room_id)
        .bind(&parsed.summary)
        .bind(&topics_json)
        .bind(&decisions_json)
        .bind(&questions_json)
        .bind(&actions_json)
        .bind(&parsed.mood_label)
        .bind(&parsed.mood_summary)
        .bind(through_id)
        .bind(total_analyzed)
        .bind(&model_name)
        .bind(now)
        .execute(pool)
        .await
        .map(|_| ())
    })
    .map_err(|err| format!("保存分析快照失败: {err}"))?;

    state
        .record_direct_ai_usage(
            Some(user_id),
            Some(room_id),
            "memory_analysis",
            &gw.settings.provider,
            &model_name,
            "completed",
            usage.input_tokens,
            usage.output_tokens,
            latency_ms as i64,
        )
        .await;

    Ok(ChatAnalysisSnapshot {
        room_id,
        summary: parsed.summary,
        topics: parsed.topics,
        decisions: parsed.decisions,
        open_questions: parsed.open_questions,
        action_items: parsed.action_items,
        mood_label: parsed.mood_label,
        mood_summary: parsed.mood_summary,
        through_message_id: through_id,
        message_count_analyzed: total_analyzed,
        model_used: model_name,
        updated_at: now,
        is_stale: false,
        new_messages_since: 0,
    })
}

fn format_transcript(messages: &[RoomMsgRow]) -> String {
    let mut out = String::new();
    for m in messages {
        let ts = m.created_at.format("%m-%d %H:%M");
        let text: String = m.content.chars().take(360).collect();
        out.push_str(&format!("[id:{} | {ts}] {}: {text}\n", m.id, m.sender));
    }
    out
}
