//! Two-Stage Signal-Gated Proactive Insight & Discussion Topic Engine.
//! Stage 1: Zero-cost deterministic signal detector (respects cooldown, opt-in policy, lock).
//! Stage 2: Structured LLM synthesis persisted in `chat_ai_insights` + WS `ai_insight` push.

use std::collections::HashSet;
use std::time::Instant;

use chrono::{Duration, Utc};
use serde::Deserialize;
use uuid::Uuid;

use super::hybrid_rag::{fetch_room_messages, RoomMsgRow};
use super::insight_store::{insert_insight, last_insight_created_at};
use super::memory_engine::load_memory_snapshot;
use super::models::{extract_json_object, ChatAiInsightView};
use crate::models::ChatMessage;
use crate::state::{with_pool, AppState, SharedState};

pub(crate) use super::insight_store::{dismiss_insight, list_active_insights};

#[derive(Deserialize)]
struct LlmInsightPayload {
    #[serde(default = "default_kind")]
    kind: String,
    #[serde(default)]
    title: String,
    #[serde(default)]
    body: String,
    #[serde(default)]
    suggested_prompts: Vec<String>,
    #[serde(default)]
    source_message_ids: Vec<String>,
    #[serde(default = "default_conf")]
    confidence: f64,
}

fn default_kind() -> String {
    "topic_nudge".into()
}
fn default_conf() -> f64 {
    0.8
}

/// Fire-and-forget entry point invoked after a new message is persisted. Zero send latency impact.
pub(crate) fn schedule_proactive_check(state: SharedState, room_id: Uuid, inserted: bool) {
    if !inserted {
        return;
    }
    let gw = state.ai_gateway_snapshot();
    if !gw.settings.proactive_enabled || gw.assistant.is_none() {
        return;
    }
    tokio::spawn(async move {
        if let Err(err) = evaluate_and_push_proactive(&state, room_id).await {
            tracing::debug!(%room_id, "proactive insight skipped/failed: {err}");
        }
    });
}

async fn evaluate_and_push_proactive(state: &SharedState, room_id: Uuid) -> Result<(), String> {
    let gw = state.ai_gateway_snapshot();
    if !gw.settings.proactive_enabled || gw.assistant.is_none() {
        return Ok(());
    }
    let Some(chat) = state.chat(room_id).await else {
        return Ok(());
    };
    if chat.is_locked {
        return Ok(());
    }
    let policy_mode: Option<String> = with_pool!(state.as_ref(), |pool| {
        sqlx::query_scalar("SELECT mode FROM room_ai_policies WHERE room_id = $1")
            .bind(room_id)
            .fetch_optional(pool)
            .await
    })
    .unwrap_or(None);
    if policy_mode.as_deref() == Some("disabled") {
        return Ok(());
    }

    let cooldown =
        std::time::Duration::from_secs(gw.settings.proactive_cooldown_secs.max(15) as u64);
    if !state
        .check_action_cooldown(room_id, Uuid::nil(), room_id, cooldown)
        .await
    {
        return Ok(());
    }
    let last_created = last_insight_created_at(state, room_id).await;
    if let Some(last) = last_created {
        if Utc::now().signed_duration_since(last)
            < Duration::seconds(gw.settings.proactive_cooldown_secs)
        {
            return Ok(());
        }
    }

    let since_ts = last_created.unwrap_or_else(|| Utc::now() - Duration::hours(24));
    let new_count: i64 = with_pool!(state.as_ref(), |pool| {
        sqlx::query_scalar(
            "SELECT CAST(COUNT(*) AS BIGINT) FROM messages \
             WHERE room_id = $1 AND recalled_at IS NULL AND TRIM(content) <> '' AND created_at > $2",
        )
        .bind(room_id)
        .bind(since_ts)
        .fetch_one(pool)
        .await
    })
    .unwrap_or(0);

    if new_count < gw.settings.proactive_min_messages {
        return Ok(());
    }

    let insight = generate_insight(
        state,
        None,
        room_id,
        &chat.title,
        chat.chat_type.as_str(),
        "auto",
    )
    .await?;
    state
        .broadcast(room_id, ChatMessage::AiInsight { insight })
        .await;
    Ok(())
}

fn detect_signal_hint(messages: &[RoomMsgRow]) -> &'static str {
    let tail = &messages[messages.len().saturating_sub(12)..];
    let has_question = tail.iter().rev().take(4).any(|m| {
        let t = m.content.trim();
        t.ends_with('?') || t.ends_with('？') || t.contains("怎么") || t.contains("有没有")
    });
    let speakers: HashSet<&str> = tail.iter().map(|m| m.sender.as_str()).collect();
    if has_question {
        "unanswered_question"
    } else if speakers.len() >= 3 && tail.len() >= 8 {
        "debate_synthesis"
    } else if tail.len() >= 10 {
        "summary_digest"
    } else {
        "topic_nudge"
    }
}

pub(crate) async fn generate_insight(
    state: &AppState,
    actor_user_id: Option<Uuid>,
    room_id: Uuid,
    room_title: &str,
    chat_type: &str,
    triggered_by: &str,
) -> Result<ChatAiInsightView, String> {
    let gw = state.ai_gateway_snapshot();
    let assistant = gw
        .assistant
        .ok_or_else(|| "AI 网关未启用或未配置 API Key".to_string())?;
    let started = Instant::now();

    let messages = fetch_room_messages(state, room_id, 36)
        .await
        .map_err(|e| format!("读取会话记录失败: {e}"))?;
    if messages.is_empty() {
        return Err("当前会话暂无消息，无法生成洞察".into());
    }

    let signal_hint = detect_signal_hint(&messages);
    let memory = load_memory_snapshot(state, room_id).await.ok().flatten();
    let memory_ctx = memory
        .as_ref()
        .map(|m| format!("【历史摘要】{}\n", m.summary))
        .unwrap_or_default();

    let mut transcript = String::new();
    for m in &messages {
        let ts = m.created_at.format("%H:%M");
        let snippet: String = m.content.chars().take(260).collect();
        transcript.push_str(&format!("[id:{} | {ts}] {}: {snippet}\n", m.id, m.sender));
    }

    let scene = if chat_type == "direct" {
        "双人对话"
    } else {
        "群聊"
    };
    let system_prompt = format!(
        "你是 EchoChat 主动对话助理。基于当前{scene}「{room_title}」的实时对话，提炼 1 条最有价值的主动提醒或讨论话题推送。\n\
         检测到的对话信号类型建议：{signal_hint}。\n\
         仅返回一个合法 JSON 对象：\n\
         {{\n\
           \"kind\": \"topic_nudge|unanswered_question|summary_digest|debate_synthesis|icebreaker\",\n\
           \"title\": \"简短醒目的标题（不超过22字）\",\n\
           \"body\": \"40~110字洞察说明，点出关键脉络、未解决的问题或值得深入探讨的角度\",\n\
           \"suggested_prompts\": [\"可直接发送的讨论话题/提问1\", \"话题2\", \"话题3\"],\n\
           \"source_message_ids\": [\"相关消息UUID\"],\n\
           \"confidence\": 0.85\n\
         }}\n\
         要求：内容自然贴合语境、有实质帮助、绝不空泛客套，使用简体中文。\n{}",
        gw.settings.system_prompt_extra
    );
    let user_prompt = format!("{memory_ctx}【最近消息】\n{transcript}");

    let model_name = assistant.active_model_name(true).to_owned();
    let res = assistant.complete_text(&system_prompt, &user_prompt, true).await;
    let latency_ms = started.elapsed().as_millis() as u64;

    let (raw, usage) = match res {
        Ok(r) => r,
        Err(err) => {
            state
                .record_direct_ai_usage(
                    actor_user_id,
                    Some(room_id),
                    "proactive_insight",
                    &gw.settings.provider,
                    &model_name,
                    "failed",
                    0,
                    0,
                    latency_ms as i64,
                )
                .await;
            return Err(format!("生成主动洞察失败: {err}"));
        }
    };

    let parsed: LlmInsightPayload =
        extract_json_object(&raw).map_err(|err| format!("解析主动洞察结果失败: {err}"))?;
    let kind = match parsed.kind.as_str() {
        "topic_nudge" | "unanswered_question" | "summary_digest" | "debate_synthesis"
        | "icebreaker" => parsed.kind,
        _ => signal_hint.to_owned(),
    };
    let title: String = parsed.title.trim().chars().take(80).collect();
    let body: String = parsed.body.trim().chars().take(500).collect();
    if title.is_empty() || body.is_empty() {
        return Err("AI 未能生成有效洞察内容".into());
    }
    let prompts: Vec<String> = parsed
        .suggested_prompts
        .into_iter()
        .map(|s| s.trim().to_owned())
        .filter(|s| !s.is_empty())
        .take(4)
        .collect();

    let insight = ChatAiInsightView {
        id: Uuid::new_v4(),
        room_id,
        kind,
        title,
        body,
        suggested_prompts: prompts,
        source_message_ids: parsed.source_message_ids,
        confidence: parsed.confidence.clamp(0.1, 1.0),
        status: "active".into(),
        triggered_by: triggered_by.into(),
        created_at: Utc::now(),
    };

    insert_insight(state, &insight)
        .await
        .map_err(|err| format!("持久化洞察失败: {err}"))?;

    state
        .record_direct_ai_usage(
            actor_user_id,
            Some(room_id),
            "proactive_insight",
            &gw.settings.provider,
            &model_name,
            "completed",
            usage.input_tokens,
            usage.output_tokens,
            latency_ms as i64,
        )
        .await;

    Ok(insight)
}
