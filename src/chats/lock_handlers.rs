//! Group emergency lock: any active group administrator (or owner) may lock a group with one
//! click to prevent content leakage, while ONLY the group owner may unlock a group-scoped lock.

use axum::{
    extract::{Path, State},
    http::{HeaderMap, StatusCode},
    Json,
};
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use utoipa::ToSchema;
use uuid::Uuid;

use super::membership_handlers::{reject_private_chat, session_user};
use crate::admin_system_lock::CHAT_LOCK_REASON;
use crate::audit::AuditEventDraft;
use crate::state::SharedState;

pub const LOCK_SCOPE_GROUP: &str = "group";
pub const LOCK_SCOPE_SYSTEM: &str = "system";

#[derive(Debug, Deserialize, ToSchema)]
pub struct UpdateGroupLockRequest {
    pub locked: bool,
}

#[derive(Debug, Serialize, ToSchema)]
pub struct GroupLockStatus {
    pub room_id: Uuid,
    pub locked: bool,
    pub locked_at: Option<DateTime<Utc>>,
    pub locked_by: Option<Uuid>,
    pub lock_scope: Option<String>,
    pub can_lock: bool,
    pub can_unlock: bool,
}

fn can_lock_for_role(role: &str) -> bool {
    matches!(role, "owner" | "admin")
}

fn can_unlock_for_role(role: &str, lock_scope: Option<&str>) -> bool {
    role == "owner" && lock_scope != Some(LOCK_SCOPE_SYSTEM)
}

#[utoipa::path(
    get,
    path = "/api/chats/{id}/lock",
    params(("id" = Uuid, Path, description = "Chat identifier")),
    responses(
        (status = 200, description = "Current group lock status", body = GroupLockStatus),
        (status = 401, description = "Missing or expired session"),
        (status = 403, description = "Viewer is not an active chat member"),
        (status = 404, description = "Chat does not exist or is a private chat")
    )
)]
pub async fn get_group_lock(
    State(state): State<SharedState>,
    Path(room_id): Path<Uuid>,
    headers: HeaderMap,
) -> Result<Json<GroupLockStatus>, StatusCode> {
    let user = session_user(&state, &headers).await?;
    state.chat(room_id).await.ok_or(StatusCode::NOT_FOUND)?;
    reject_private_chat(&state, room_id).await?;
    let Some((status, role)) = state
        .membership_identity(room_id, user.id)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
    else {
        return Err(StatusCode::FORBIDDEN);
    };
    if status != "active" {
        return Err(StatusCode::FORBIDDEN);
    }
    let (locked_at, locked_by, lock_scope) = state
        .chat_lock_meta(room_id)
        .await
        .map_err(|error| {
            tracing::error!("read chat lock metadata failed: {error}");
            StatusCode::INTERNAL_SERVER_ERROR
        })?
        .ok_or(StatusCode::NOT_FOUND)?;
    let locked = locked_at.is_some();
    Ok(Json(GroupLockStatus {
        room_id,
        locked,
        locked_at,
        locked_by,
        can_lock: can_lock_for_role(&role),
        can_unlock: locked && can_unlock_for_role(&role, lock_scope.as_deref()),
        lock_scope,
    }))
}

#[utoipa::path(
    put,
    path = "/api/chats/{id}/lock",
    params(("id" = Uuid, Path, description = "Chat identifier")),
    request_body = UpdateGroupLockRequest,
    responses(
        (status = 200, description = "Updated group lock status", body = GroupLockStatus),
        (status = 401, description = "Missing or expired session"),
        (status = 403, description = "Insufficient role (locking requires admin/owner; unlocking requires group owner only)"),
        (status = 404, description = "Chat does not exist or is a private chat")
    )
)]
pub async fn update_group_lock(
    State(state): State<SharedState>,
    Path(room_id): Path<Uuid>,
    headers: HeaderMap,
    Json(request): Json<UpdateGroupLockRequest>,
) -> Result<Json<GroupLockStatus>, StatusCode> {
    let actor = session_user(&state, &headers).await?;
    state.chat(room_id).await.ok_or(StatusCode::NOT_FOUND)?;
    reject_private_chat(&state, room_id).await?;
    let Some((status, role)) = state
        .membership_identity(room_id, actor.id)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
    else {
        return Err(StatusCode::FORBIDDEN);
    };
    if status != "active" {
        return Err(StatusCode::FORBIDDEN);
    }

    let (current_locked_at, current_locked_by, current_scope) = state
        .chat_lock_meta(room_id)
        .await
        .map_err(|error| {
            tracing::error!("read chat lock metadata failed: {error}");
            StatusCode::INTERNAL_SERVER_ERROR
        })?
        .ok_or(StatusCode::NOT_FOUND)?;

    if request.locked {
        if !can_lock_for_role(&role) {
            return Err(StatusCode::FORBIDDEN);
        }
        // Preserve a deployment-wide system admin lock rather than downgrading its scope.
        if current_locked_at.is_some() && current_scope.as_deref() == Some(LOCK_SCOPE_SYSTEM) {
            return Ok(Json(GroupLockStatus {
                room_id,
                locked: true,
                locked_at: current_locked_at,
                locked_by: current_locked_by,
                lock_scope: current_scope,
                can_lock: true,
                can_unlock: false,
            }));
        }
        let updated = state
            .set_chat_locked_with_meta(room_id, true, Some(actor.id), Some(LOCK_SCOPE_GROUP))
            .await
            .map_err(|error| {
                tracing::error!("lock group failed: {error}");
                StatusCode::INTERNAL_SERVER_ERROR
            })?;
        if !updated {
            return Err(StatusCode::NOT_FOUND);
        }
        let _ = state.sync_chat_projection(room_id, false).await;
        let _ = state
            .record_audit_event(
                AuditEventDraft::chat(&actor, room_id, "chat.lock.updated")
                    .target("room", room_id)
                    .detail("locked", true)
                    .detail("scope", LOCK_SCOPE_GROUP),
            )
            .await;
        state
            .restart_chat_connections(room_id, CHAT_LOCK_REASON)
            .await;
    } else {
        // Strict requirement: ONLY the group owner may unlock a group lock, and never a system lock.
        if !can_unlock_for_role(&role, current_scope.as_deref()) {
            return Err(StatusCode::FORBIDDEN);
        }
        let updated = state
            .set_chat_locked_with_meta(room_id, false, None, None)
            .await
            .map_err(|error| {
                tracing::error!("unlock group failed: {error}");
                StatusCode::INTERNAL_SERVER_ERROR
            })?;
        if !updated {
            return Err(StatusCode::NOT_FOUND);
        }
        let _ = state.sync_chat_projection(room_id, false).await;
        let _ = state
            .record_audit_event(
                AuditEventDraft::chat(&actor, room_id, "chat.lock.updated")
                    .target("room", room_id)
                    .detail("locked", false)
                    .detail("scope", LOCK_SCOPE_GROUP),
            )
            .await;
    }

    let (locked_at, locked_by, lock_scope) = state
        .chat_lock_meta(room_id)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
        .ok_or(StatusCode::NOT_FOUND)?;
    let locked = locked_at.is_some();
    Ok(Json(GroupLockStatus {
        room_id,
        locked,
        locked_at,
        locked_by,
        can_lock: can_lock_for_role(&role),
        can_unlock: locked && can_unlock_for_role(&role, lock_scope.as_deref()),
        lock_scope,
    }))
}
