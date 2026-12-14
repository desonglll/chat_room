//! HTTP handler for per-message read/unread member breakdown.

use axum::{
    extract::{Path, State},
    http::{HeaderMap, StatusCode},
    Json,
};
use uuid::Uuid;

use crate::messages::read_store::MessageReadDetails;
use crate::state::SharedState;
use crate::user_handlers::bearer_token;

fn internal_error(error: impl std::fmt::Display) -> StatusCode {
    tracing::error!("message read receipt handler failed: {error}");
    StatusCode::INTERNAL_SERVER_ERROR
}

/// `GET /api/chats/:id/messages/:message_id/reads`
/// Returns exact `read_by` and `unread_by` member lists for a single message.
pub async fn get_message_reads(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Path((room_id, message_id)): Path<(Uuid, Uuid)>,
) -> Result<Json<MessageReadDetails>, StatusCode> {
    let token = bearer_token(&headers)?;
    let user = state
        .session_user(token)
        .await
        .map_err(internal_error)?
        .ok_or(StatusCode::UNAUTHORIZED)?;
    crate::admin_system_lock::require_chat_unlocked(&state, room_id).await?;
    let can_read = state
        .can_read_chat(room_id, user.id)
        .await
        .map_err(internal_error)?;
    if !can_read {
        return Err(StatusCode::FORBIDDEN);
    }
    let details = state
        .message_read_details(room_id, message_id)
        .await
        .map_err(internal_error)?
        .ok_or(StatusCode::NOT_FOUND)?;
    Ok(Json(details))
}
