//! Low-latency Smart Composer Assist powered by `fast_model`:
//! 1. `smart_reply`: 3-4 context-grounded quick replies tailored to recent messages & reply target.
//! 2. `topic_starters`: 3 natural follow-up discussion topics based on chat history & memory.
//! 3. `rewrite`: polish/tone-shift/concise/expand/translate the user's current composer draft.

use std::time::Instant;

use serde::Deserialize;
use uuid::Uuid;

use super::hybrid_rag::fetch_room_messages;
use super::memory_engine::load_memory_snapshot;
use super::models::{extract_json_object, ComposerAssistRequest, ComposerAssistResponse};
use crate::state::AppState;

#[derive(Deserialize)]
struct LlmComposerPayload {
    #[serde(default)]
    suggestions: Vec<String>,
    #[serde(default)]
    rewritten_draft: Option<String>,
    #[serde(default)]
    rationale: String,
}

pub(crate) async fn run_composer_assist(
    state: &AppState,
    user_id: Uuid,
    username: &str,
    room_id: Uuid,
    room_title: &str,
    req: ComposerAssistRequest,
) -> Result<ComposerAssistResponse, String> {
    let gw = state.ai_gateway_snapshot();
    if !gw.settings.composer_assist_enabled {
        return Err("管理员已关闭输入框智能建议功能".into());
    }
    let assistant = gw
        .assistant
        .ok_or_else(|| "AI 网关未启用或未配置 API Key".to_string())?;
    let started = Instant::now();

    let mode = match req.mode.trim() {
        "rewrite" => "rewrite",
        "topic_starters" => "topic_starters",
        _ => "smart_reply",
    };

    if mode == "rewrite" && req.draft.trim().is_empty() {
        return Err("请先输入草稿内容再使用改写功能".into());
    }

    let messages = fetch_room_messages(state, room_id, 20)
        .await
        .map_err(|e| format!("读取会话上下文失败: {e}"))?;
    let memory = load_memory_snapshot(state, room_id).await.ok().flatten();

    let mut transcript = String::new();
    for m in &messages {
        let marker = if req.reply_to_message_id == Some(m.id) {
            "[正在回复此条] "
        } else {
            ""
        };
        let body: String = m.content.chars().take(240).collect();
        transcript.push_str(&format!("{marker}{}: {body}\n", m.sender));
    }

    let memory_hint = memory
        .as_ref()
        .map(|m| format!("【会话背景摘要】{}\n", m.summary))
        .unwrap_or_default();

    let draft_clean: String = req.draft.trim().chars().take(1200).collect();
    let tone_instruction = match req.tone.trim() {
        "professional" => "更专业、克制、逻辑清晰",
        "friendly" => "更友好、温暖、自然拉近距离",
        "concise" => "大幅精简、直截了当、去冗余",
        "expand" => "补充细节与礼貌衔接，表达更充分",
        "translate_en" => "地道自然地翻译为英文",
        "translate_zh" => "地道自然地翻译为简体中文",
        _ => "表达更清晰、顺畅、得体",
    };

    let (system_prompt, user_prompt) = match mode {
        "rewrite" => (
            format!(
                "你是 EchoChat 输入框实时润色助手。当前用户「{username}」正在会话「{room_title}」中编辑消息。\n\
                 请按要求将草稿改写得「{tone_instruction}」，同时给出 2 条不同风格的备选改写。\n\
                 仅返回合法 JSON：\n\
                 {{\"rewritten_draft\": \"首选改写文本\", \"suggestions\": [\"备选1\", \"备选2\"], \"rationale\": \"一句话说明优化点\"}}\n{}",
                gw.settings.system_prompt_extra
            ),
            format!("{memory_hint}【近期对话】\n{transcript}\n【用户草稿】\n{draft_clean}"),
        ),
        "topic_starters" => (
            format!(
                "你是 EchoChat 话题激发助手。当前用户「{username}」在会话「{room_title}」中想发起有质量的新讨论或延续话题。\n\
                 请结合历史摘要与近期聊天，生成 3 条自然、具体、可直接发送的讨论开场白（避免空洞寒暄）。\n\
                 仅返回合法 JSON：\n\
                 {{\"suggestions\": [\"话题1\", \"话题2\", \"话题3\"], \"rewritten_draft\": null, \"rationale\": \"一句话说明话题切入点\"}}\n{}",
                gw.settings.system_prompt_extra
            ),
            format!("{memory_hint}【近期对话】\n{transcript}"),
        ),
        _ => (
            format!(
                "你是 EchoChat 输入框智能回复助手。当前用户「{username}」在会话「{room_title}」中准备回复。\n\
                 请结合最近聊天记录（若有用户半成品草稿，可围绕草稿补全），给出 3~4 条风格各异、简短自然、可直接发送的回复建议。\n\
                 仅返回合法 JSON：\n\
                 {{\"suggestions\": [\"回复1\", \"回复2\", \"回复3\"], \"rewritten_draft\": null, \"rationale\": \"一句话概括当前对话焦点\"}}\n{}",
                gw.settings.system_prompt_extra
            ),
            format!(
                "{memory_hint}【近期对话】\n{transcript}\n{}",
                if draft_clean.is_empty() {
                    String::new()
                } else {
                    format!("【当前输入框已有草稿】\n{draft_clean}")
                }
            ),
        ),
    };

    let model_name = assistant.active_model_name(true).to_owned();
    let res = assistant.complete_text(&system_prompt, &user_prompt, true).await;
    let latency_ms = started.elapsed().as_millis() as u64;

    let (raw, usage) = match res {
        Ok(r) => r,
        Err(err) => {
            state
                .record_direct_ai_usage(
                    Some(user_id),
                    Some(room_id),
                    "composer_assist",
                    &gw.settings.provider,
                    &model_name,
                    "failed",
                    0,
                    0,
                    latency_ms as i64,
                )
                .await;
            return Err(format!("输入框建议生成失败: {err}"));
        }
    };

    let parsed: LlmComposerPayload = extract_json_object(&raw)
        .map_err(|err| format!("解析建议结果失败: {err}"))?;

    let suggestions: Vec<String> = parsed
        .suggestions
        .into_iter()
        .map(|s| s.trim().to_owned())
        .filter(|s| !s.is_empty())
        .take(4)
        .collect();
    let rewritten = parsed
        .rewritten_draft
        .map(|s| s.trim().to_owned())
        .filter(|s| !s.is_empty());

    state
        .record_direct_ai_usage(
            Some(user_id),
            Some(room_id),
            "composer_assist",
            &gw.settings.provider,
            &model_name,
            "completed",
            usage.input_tokens,
            usage.output_tokens,
            latency_ms as i64,
        )
        .await;

    Ok(ComposerAssistResponse {
        mode: mode.into(),
        suggestions,
        rewritten_draft: rewritten,
        rationale: parsed.rationale.trim().to_owned(),
        model_used: model_name,
        latency_ms,
    })
}
