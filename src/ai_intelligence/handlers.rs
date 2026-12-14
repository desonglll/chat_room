//! Room-authorized HTTP handlers for AI Intelligence endpoints.

use axum::{
    extract::{Path, State},
    http::{HeaderMap, StatusCode},
    Json,
};
use uuid::Uuid;

use super::{
    composer_assist::run_composer_assist,
    hybrid_rag::answer_room_question,
    memory_engine::{load_memory_snapshot, refresh_chat_analysis},
    models::{
        ChatAiInsightView, ChatAiStatusResponse, ChatAnalysisSnapshot, ComposerAssistRequest,
        ComposerAssistResponse, HybridAskRequest, HybridAskResponse,
    },
    proactive_engine::{dismiss_insight, generate_insight, list_active_insights},
};
use crate::{
    models::{Chat, ChatMessage, User},
    state::{with_pool, SharedState},
    user_handlers::bearer_token,
};

async fn authorize_room_ai(
    state: &SharedState,
    room_id: Uuid,
    headers: &HeaderMap,
) -> Result<(User, Chat, String), (StatusCode, String)> {
    let token = bearer_token(headers).map_err(|s| (s, "missing session token".into()))?;
    let user = state
        .session_user(token)
        .await
        .map_err(|_| (StatusCode::INTERNAL_SERVER_ERROR, "session lookup failed".into()))?
        .ok_or_else(|| (StatusCode::UNAUTHORIZED, "unauthorized".into()))?;
    let chat = state
        .chat(room_id)
        .await
        .ok_or_else(|| (StatusCode::NOT_FOUND, "chat not found".into()))?;
    if chat.is_locked {
        return Err((StatusCode::LOCKED, "当前会话已锁定，AI 暂停服务".into()));
    }
    let can_read = state
        .can_read_chat(room_id, user.id)
        .await
        .map_err(|_| (StatusCode::INTERNAL_SERVER_ERROR, "permission check failed".into()))?;
    if !can_read {
        return Err((StatusCode::FORBIDDEN, "无权访问该会话".into()));
    }
    let policy_mode: String = with_pool!(state.as_ref(), |pool| {
        sqlx::query_scalar("SELECT mode FROM room_ai_policies WHERE room_id = $1")
            .bind(room_id)
            .fetch_optional(pool)
            .await
    })
    .unwrap_or(None)
    .unwrap_or_else(|| "members".into());

    if policy_mode == "disabled" {
        return Err((StatusCode::FORBIDDEN, "该会话已禁用 AI 功能".into()));
    }
    if policy_mode == "admins" {
        let is_mgr = state
            .has_chat_permission(room_id, user.id, "members.review")
            .await
            .unwrap_or(false);
        if !is_mgr {
            return Err((StatusCode::FORBIDDEN, "该会话仅允许管理员使用 AI".into()));
        }
    }
    Ok((user, chat, policy_mode))
}

pub async fn chat_ai_status(
    State(state): State<SharedState>,
    Path(room_id): Path<Uuid>,
    headers: HeaderMap,
) -> Result<Json<ChatAiStatusResponse>, (StatusCode, String)> {
    let token = bearer_token(&headers).map_err(|s| (s, "missing session token".into()))?;
    let user = state
        .session_user(token)
        .await
        .map_err(|_| (StatusCode::INTERNAL_SERVER_ERROR, "session lookup failed".into()))?
        .ok_or_else(|| (StatusCode::UNAUTHORIZED, "unauthorized".into()))?;
    let chat = state
        .chat(room_id)
        .await
        .ok_or_else(|| (StatusCode::NOT_FOUND, "chat not found".into()))?;
    if !state
        .can_read_chat(room_id, user.id)
        .await
        .map_err(|_| (StatusCode::INTERNAL_SERVER_ERROR, "permission check failed".into()))?
    {
        return Err((StatusCode::FORBIDDEN, "forbidden".into()));
    }

    let gw = state.ai_gateway_snapshot();
    let policy_mode: String = with_pool!(state.as_ref(), |pool| {
        sqlx::query_scalar("SELECT mode FROM room_ai_policies WHERE room_id = $1")
            .bind(room_id)
            .fetch_optional(pool)
            .await
    })
    .unwrap_or(None)
    .unwrap_or_else(|| "members".into());

    let (active_insights, has_analysis): (i64, bool) = async {
        with_pool!(state.as_ref(), |pool| {
            let cnt: i64 = sqlx::query_scalar(
                "SELECT CAST(COUNT(*) AS BIGINT) FROM chat_ai_insights WHERE room_id = $1 AND status = 'active'",
            )
            .bind(room_id)
            .fetch_one(pool)
            .await?;
            let has: bool = sqlx::query_scalar(
                "SELECT EXISTS(SELECT 1 FROM chat_memory_snapshots WHERE room_id = $1)",
            )
            .bind(room_id)
            .fetch_one(pool)
            .await?;
            Ok::<_, sqlx::Error>((cnt, has))
        })
    }
    .await
    .unwrap_or((0, false));

    let effective_enabled = gw.assistant.is_some() && !chat.is_locked && policy_mode != "disabled";
    Ok(Json(ChatAiStatusResponse {
        enabled: effective_enabled,
        status: gw.status(),
        policy_mode,
        proactive_enabled: effective_enabled && gw.settings.proactive_enabled,
        composer_assist_enabled: effective_enabled && gw.settings.composer_assist_enabled,
        active_insights_count: active_insights,
        has_analysis,
    }))
}

pub async fn get_analysis(
    State(state): State<SharedState>,
    Path(room_id): Path<Uuid>,
    headers: HeaderMap,
) -> Result<Json<Option<ChatAnalysisSnapshot>>, (StatusCode, String)> {
    let _ = authorize_room_ai(&state, room_id, &headers).await?;
    let snap = load_memory_snapshot(&state, room_id)
        .await
        .map_err(|e| (StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    Ok(Json(snap))
}

pub async fn post_refresh_analysis(
    State(state): State<SharedState>,
    Path(room_id): Path<Uuid>,
    headers: HeaderMap,
) -> Result<Json<ChatAnalysisSnapshot>, (StatusCode, String)> {
    let (user, chat, _) = authorize_room_ai(&state, room_id, &headers).await?;
    let snap = refresh_chat_analysis(&state, user.id, room_id, &chat.title, chat.chat_type.as_str())
        .await
        .map_err(|e| (StatusCode::BAD_GATEWAY, e))?;
    Ok(Json(snap))
}

pub async fn post_hybrid_ask(
    State(state): State<SharedState>,
    Path(room_id): Path<Uuid>,
    headers: HeaderMap,
    Json(req): Json<HybridAskRequest>,
) -> Result<Json<HybridAskResponse>, (StatusCode, String)> {
    let (user, chat, _) = authorize_room_ai(&state, room_id, &headers).await?;
    let q = req.question.trim();
    if q.is_empty() || q.chars().count() > 2000 {
        return Err((StatusCode::BAD_REQUEST, "问题不能为空且不超过 2000 字".into()));
    }
    let resp = answer_room_question(
        &state,
        user.id,
        room_id,
        &chat.title,
        q,
        req.top_k.unwrap_or(6),
    )
    .await
    .map_err(|e| (StatusCode::BAD_GATEWAY, e))?;
    Ok(Json(resp))
}

pub async fn get_insights(
    State(state): State<SharedState>,
    Path(room_id): Path<Uuid>,
    headers: HeaderMap,
) -> Result<Json<Vec<ChatAiInsightView>>, (StatusCode, String)> {
    let _ = authorize_room_ai(&state, room_id, &headers).await?;
    let items = list_active_insights(&state, room_id, 6)
        .await
        .map_err(|e| (StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    Ok(Json(items))
}

pub async fn post_generate_insight(
    State(state): State<SharedState>,
    Path(room_id): Path<Uuid>,
    headers: HeaderMap,
) -> Result<Json<ChatAiInsightView>, (StatusCode, String)> {
    let (user, chat, _) = authorize_room_ai(&state, room_id, &headers).await?;
    let insight = generate_insight(
        &state,
        Some(user.id),
        room_id,
        &chat.title,
        chat.chat_type.as_str(),
        "manual",
    )
    .await
    .map_err(|e| (StatusCode::BAD_GATEWAY, e))?;
    state
        .broadcast(
            room_id,
            ChatMessage::AiInsight {
                insight: insight.clone(),
            },
        )
        .await;
    Ok(Json(insight))
}

pub async fn post_dismiss_insight(
    State(state): State<SharedState>,
    Path((room_id, insight_id)): Path<(Uuid, Uuid)>,
    headers: HeaderMap,
) -> Result<StatusCode, (StatusCode, String)> {
    let _ = authorize_room_ai(&state, room_id, &headers).await?;
    let updated = dismiss_insight(&state, room_id, insight_id)
        .await
        .map_err(|e| (StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    if !updated {
        return Err((StatusCode::NOT_FOUND, "insight not found".into()));
    }
    Ok(StatusCode::NO_CONTENT)
}

pub async fn post_composer_assist(
    State(state): State<SharedState>,
    Path(room_id): Path<Uuid>,
    headers: HeaderMap,
    Json(req): Json<ComposerAssistRequest>,
) -> Result<Json<ComposerAssistResponse>, (StatusCode, String)> {
    let (user, chat, _) = authorize_room_ai(&state, room_id, &headers).await?;
    let resp = run_composer_assist(&state, user.id, &user.username, room_id, &chat.title, req)
        .await
        .map_err(|e| (StatusCode::BAD_GATEWAY, e))?;
    Ok(Json(resp))
}
