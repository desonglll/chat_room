//! Explicit chat membership lifecycle endpoints.

use axum::{
    extract::{Path, State},
    http::{HeaderMap, StatusCode},
    Json,
};
use uuid::Uuid;

use crate::admin_system_lock::require_chat_unlocked;
use crate::audit::AuditEventDraft;
use crate::handlers::authorize_chat;
use crate::models::{
    ChatMembership, ChatMessage, InviteMemberRequest, JoinChatRequest, UpdateNicknameRequest,
};
use crate::state::SharedState;
use crate::user_handlers::bearer_token;

const MAX_NICKNAME_CHARS: usize = 48;

pub use super::governance_handlers::update_member;

pub(crate) async fn session_user(
    state: &SharedState,
    headers: &HeaderMap,
) -> Result<crate::models::User, StatusCode> {
    let token = bearer_token(headers)?;
    state
        .session_user(token)
        .await
        .map_err(|error| {
            tracing::error!("load membership session failed: {}", error);
            StatusCode::INTERNAL_SERVER_ERROR
        })?
        .ok_or(StatusCode::UNAUTHORIZED)
}

pub(crate) async fn require_permission(
    state: &SharedState,
    room_id: Uuid,
    user_id: Uuid,
    permission: &str,
) -> Result<(), StatusCode> {
    state
        .has_chat_permission(room_id, user_id, permission)
        .await
        .map_err(|error| {
            tracing::error!("check chat permission failed: {}", error);
            StatusCode::INTERNAL_SERVER_ERROR
        })?
        .then_some(())
        .ok_or(StatusCode::FORBIDDEN)
}

/// A private chat has no roster and no settings to manage: to anyone asking to manage one,
/// it does not exist.
pub(crate) async fn reject_private_chat(
    state: &SharedState,
    room_id: Uuid,
) -> Result<(), StatusCode> {
    if state.is_private_chat(room_id).await {
        return Err(StatusCode::NOT_FOUND);
    }
    Ok(())
}

pub(crate) async fn publish_membership_joined(
    state: &SharedState,
    room_id: Uuid,
    username: &str,
) -> Result<(), StatusCode> {
    // TG-202: a channel subscription is silent; see `chats::channels`.
    if state.is_channel(room_id).await {
        return Ok(());
    }
    let participants = state.chat_participants(room_id).await.map_err(|error| {
        tracing::error!(
            "load participants after membership change failed: {}",
            error
        );
        StatusCode::INTERNAL_SERVER_ERROR
    })?;
    state
        .broadcast(
            room_id,
            ChatMessage::System {
                // Frozen wire value: released clients match `/^(.*) joined the room$/`.
                content: format!("{} joined the room", username),
                members: Some(state.connected_members(room_id).await),
                participants: Some(participants),
            },
        )
        .await;
    Ok(())
}

pub async fn request_join(
    State(state): State<SharedState>,
    Path(room_id): Path<Uuid>,
    headers: HeaderMap,
    Json(request): Json<JoinChatRequest>,
) -> Result<(StatusCode, Json<ChatMembership>), StatusCode> {
    let user = session_user(&state, &headers).await?;
    require_chat_unlocked(&state, room_id).await?;
    reject_private_chat(&state, room_id).await?;
    let chat = state.chat(room_id).await.ok_or(StatusCode::NOT_FOUND)?;
    if state
        .chat_banned(room_id, user.id)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
    {
        return Err(StatusCode::FORBIDDEN);
    }
    if !authorize_chat(&chat, request.password.as_deref()) {
        return Err(StatusCode::UNAUTHORIZED);
    }
    let previous = state
        .membership_identity(room_id, user.id)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
    let membership = state
        .request_chat_membership(room_id, user.id, chat.join_policy == "open")
        .await
        .map_err(|error| {
            tracing::error!("request chat membership failed: {}", error);
            StatusCode::INTERNAL_SERVER_ERROR
        })?;
    if membership.status == "active"
        && previous
            .as_ref()
            .is_none_or(|(status, _)| status != "active")
    {
        publish_membership_joined(&state, room_id, &user.username).await?;
    }
    let status = if membership.status == "active" {
        StatusCode::OK
    } else {
        StatusCode::ACCEPTED
    };
    Ok((status, Json(membership)))
}

pub async fn list_members(
    State(state): State<SharedState>,
    Path(room_id): Path<Uuid>,
    headers: HeaderMap,
) -> Result<Json<Vec<ChatMembership>>, StatusCode> {
    reject_private_chat(&state, room_id).await?;
    crate::admin_system_lock::require_chat_unlocked(&state, room_id).await?;
    let user = session_user(&state, &headers).await?;
    // TG-1208: an admin who may only ban (no `members.review`) still manages the banned
    // list, so they read exactly those rows; the roster and join requests stay reviewers'.
    let may_review = state
        .has_chat_permission(room_id, user.id, "members.review")
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
    if !may_review {
        require_permission(&state, room_id, user.id, "members.ban").await?;
    }
    let mut members = if may_review {
        state.chat_members(room_id).await.map_err(|error| {
            tracing::error!("list chat memberships failed: {}", error);
            StatusCode::INTERNAL_SERVER_ERROR
        })?
    } else {
        Vec::new()
    };
    members.extend(
        state
            .banned_chat_members(room_id)
            .await
            .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?,
    );
    Ok(Json(members))
}

pub async fn invite_member(
    State(state): State<SharedState>,
    Path(room_id): Path<Uuid>,
    headers: HeaderMap,
    Json(request): Json<InviteMemberRequest>,
) -> Result<Json<ChatMembership>, StatusCode> {
    reject_private_chat(&state, room_id).await?;
    crate::admin_system_lock::require_chat_unlocked(&state, room_id).await?;
    let user = session_user(&state, &headers).await?;
    require_permission(&state, room_id, user.id, "members.invite").await?;
    let username = request.username.trim().trim_start_matches('@');
    if username.is_empty() {
        return Err(StatusCode::BAD_REQUEST);
    }
    // TG-505: the invitee's `group_invites` privacy rule (Telegram's USER_PRIVACY_RESTRICTED).
    if !state
        .group_invite_allowed(user.id, username)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
    {
        return Err(StatusCode::FORBIDDEN);
    }
    state
        .record_audit_event(
            AuditEventDraft::chat(&user, room_id, "room.member.invite_requested")
                .target("username", username),
        )
        .await
        .map_err(|error| {
            tracing::error!("required Chat invitation audit failed: {error}");
            StatusCode::INTERNAL_SERVER_ERROR
        })?;
    let membership = state
        .invite_chat_member(room_id, user.id, username)
        .await
        .map_err(|error| {
            tracing::error!("invite chat member failed: {}", error);
            StatusCode::INTERNAL_SERVER_ERROR
        })?
        .ok_or(StatusCode::NOT_FOUND)?;
    if request.direct && membership.status != "active" {
        if let Some(active) = state
            .activate_chat_member(room_id, membership.user_id)
            .await
            .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
        {
            let _ = state.settle_membership_change(room_id).await;
            let _ = publish_membership_joined(&state, room_id, &active.username).await;
            return Ok(Json(active));
        }
    }
    Ok(Json(membership))
}

/// Set the caller's own nickname within one chat. Any active member can do this —
/// unlike role/approval actions, it needs no management permission.
pub async fn update_own_nickname(
    State(state): State<SharedState>,
    Path(room_id): Path<Uuid>,
    headers: HeaderMap,
    Json(request): Json<UpdateNicknameRequest>,
) -> Result<Json<ChatMembership>, StatusCode> {
    reject_private_chat(&state, room_id).await?;
    crate::admin_system_lock::require_chat_unlocked(&state, room_id).await?;
    let user = session_user(&state, &headers).await?;
    let nickname = request.nickname.trim();
    if nickname.chars().count() > MAX_NICKNAME_CHARS || nickname.chars().any(char::is_control) {
        return Err(StatusCode::BAD_REQUEST);
    }
    state
        .set_own_nickname(room_id, user.id, nickname)
        .await
        .map_err(|error| {
            tracing::error!("update own nickname failed: {}", error);
            StatusCode::INTERNAL_SERVER_ERROR
        })?
        .map(Json)
        .ok_or(StatusCode::NOT_FOUND)
}

/// Leave a chat permanently until the account explicitly joins it again.
pub async fn leave_chat(
    State(state): State<SharedState>,
    Path(room_id): Path<Uuid>,
    headers: HeaderMap,
) -> Result<StatusCode, StatusCode> {
    reject_private_chat(&state, room_id).await?;
    let user = session_user(&state, &headers).await?;
    if state.chat(room_id).await.is_none() {
        return Err(StatusCode::NOT_FOUND);
    }
    let removed = state
        .delete_chat_membership(room_id, user.id, true)
        .await
        .map_err(|error| {
            tracing::error!("remove chat participant failed: {}", error);
            StatusCode::INTERNAL_SERVER_ERROR
        })?;
    let Some(removed) = removed else {
        if state
            .chat_membership(room_id, user.id)
            .await
            .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
            .is_some_and(|membership| membership.role == "owner")
        {
            return Err(StatusCode::CONFLICT);
        }
        return Ok(StatusCode::NO_CONTENT);
    };

    let members = state.remove_connected_member(room_id, user.id).await;
    if state.is_channel(room_id).await {
        // TG-202: unsubscribing is silent, like subscribing.
        state
            .disconnect_chat_member(room_id, user.id, "membership left")
            .await;
        return Ok(StatusCode::NO_CONTENT);
    }
    let participants = state.chat_participants(room_id).await.map_err(|error| {
        tracing::error!("reload chat participants after leave failed: {}", error);
        StatusCode::INTERNAL_SERVER_ERROR
    })?;
    state
        .broadcast(
            room_id,
            ChatMessage::System {
                // Frozen wire value: released clients match `/^(.*) left the room$/`.
                content: format!("{} left the room", removed.username),
                members: Some(members),
                participants: Some(participants),
            },
        )
        .await;
    state
        .disconnect_chat_member(room_id, user.id, "membership left")
        .await;
    Ok(StatusCode::NO_CONTENT)
}
