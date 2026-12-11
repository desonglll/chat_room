//! Self-service username rename, availability check, exact `@username` lookup,
//! and pending group-invitation inbox for the signed-in account.

use std::sync::Arc;

use axum::{
    extract::{Path, Query, State},
    http::{HeaderMap, StatusCode},
    routing::{delete, get, put},
    Json, Router,
};
use serde::{Deserialize, Serialize};
use utoipa::ToSchema;
use uuid::Uuid;

use crate::chats::models::PendingGroupInvitation;
use crate::models::User;
use crate::social::models::SocialUser;
use crate::state::{with_pool, AppState, SharedState};
use crate::user_handlers::{bearer_token, optional_bearer_token};

async fn session_user(state: &SharedState, headers: &HeaderMap) -> Result<User, StatusCode> {
    let token = bearer_token(headers)?;
    state
        .session_user(token)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
        .ok_or(StatusCode::UNAUTHORIZED)
}

const MIN_USERNAME_CHARS: usize = 2;
const MAX_USERNAME_CHARS: usize = 32;

const RESERVED_USERNAMES: &[&str] = &[
    "admin",
    "administrator",
    "api",
    "auth",
    "bot",
    "by-username",
    "chat",
    "chats",
    "help",
    "invite",
    "login",
    "logout",
    "me",
    "owner",
    "public",
    "register",
    "root",
    "search",
    "settings",
    "support",
    "system",
    "username",
    "users",
    "ws",
];

#[derive(Debug, Deserialize)]
pub struct UsernameCheckQuery {
    pub username: String,
}

#[derive(Debug, Serialize, ToSchema)]
pub struct UsernameCheckResponse {
    pub available: bool,
    pub normalized: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub reason: Option<String>,
}

#[derive(Debug, Deserialize, ToSchema)]
pub struct UpdateUsernameRequest {
    pub username: String,
}

pub(crate) fn routes() -> Router<Arc<AppState>> {
    Router::new()
        .route("/api/users/username/check", get(check_username))
        .route("/api/users/me/username", put(update_username))
        .route("/api/users/by-username/:username", get(lookup_by_username))
        .route("/api/users/me/invitations", get(list_my_invitations))
        .route(
            "/api/users/me/invitations/:room_id",
            delete(decline_my_invitation),
        )
}

/// Normalize and validate a user handle/username. Rejects empty, too short/long,
/// whitespace, control chars, URL-unsafe delimiters, and reserved system paths.
pub(crate) fn normalize_new_username(raw: &str) -> Result<String, &'static str> {
    let trimmed = raw.trim().trim_start_matches('@');
    let len = trimmed.chars().count();
    if len < MIN_USERNAME_CHARS {
        return Err("too_short");
    }
    if len > MAX_USERNAME_CHARS {
        return Err("too_long");
    }
    if trimmed.chars().any(|ch| {
        ch.is_control()
            || ch.is_whitespace()
            || matches!(ch, '@' | '/' | '\\' | '?' | '#' | '%' | ':' | '<' | '>')
    }) {
        return Err("invalid_chars");
    }
    let lower = trimmed.to_lowercase();
    if RESERVED_USERNAMES.contains(&lower.as_str()) {
        return Err("reserved");
    }
    Ok(trimmed.to_owned())
}

impl AppState {
    pub(crate) async fn username_taken_by_other(
        &self,
        username: &str,
        exclude_user_id: Option<Uuid>,
    ) -> Result<bool, sqlx::Error> {
        let user_taken: bool = with_pool!(self, |pool| {
            sqlx::query_scalar(
                "SELECT EXISTS(SELECT 1 FROM users \
                 WHERE LOWER(username) = LOWER($1) AND ($2 IS NULL OR id <> $2))",
            )
            .bind(username)
            .bind(exclude_user_id)
            .fetch_one(pool)
            .await
        })?;
        if user_taken {
            return Ok(true);
        }
        with_pool!(self, |pool| {
            sqlx::query_scalar(
                "SELECT EXISTS(SELECT 1 FROM chats \
                 WHERE LOWER(username) = LOWER($1) AND deleted_at IS NULL)",
            )
            .bind(username)
            .fetch_one(pool)
            .await
        })
    }

    pub(crate) async fn update_account_username(
        &self,
        user_id: Uuid,
        username: &str,
    ) -> Result<Option<User>, sqlx::Error> {
        let updated = with_pool!(self, |pool| {
            sqlx::query("UPDATE users SET username = $1 WHERE id = $2")
                .bind(username)
                .bind(user_id)
                .execute(pool)
                .await
                .map(|result| result.rows_affected() > 0)
        })?;
        if !updated {
            return Ok(None);
        }
        self.invalidate_user_sessions(user_id).await;
        self.user_by_id(user_id).await
    }

    async fn lookup_social_user_by_username(
        &self,
        viewer_id: Uuid,
        username: &str,
    ) -> Result<Option<SocialUser>, sqlx::Error> {
        with_pool!(self, |pool| {
            sqlx::query_as(
                "SELECT users.id, users.username, users.avatar_emoji, users.display_name, \
                 users.signature, COALESCE(remarks.remark, '') AS remark, CASE \
                   WHEN users.id = $1 THEN 'self' \
                   WHEN friendships.status = 'accepted' THEN 'friend' \
                   WHEN friendships.requested_by_id = $1 THEN 'outgoing' \
                   WHEN friendships.status = 'pending' THEN 'incoming' \
                   ELSE 'none' END AS relationship \
                 FROM users LEFT JOIN friendships ON \
                   (friendships.user_low_id = $1 AND friendships.user_high_id = users.id) OR \
                   (friendships.user_high_id = $1 AND friendships.user_low_id = users.id) \
                 LEFT JOIN friend_remarks AS remarks ON remarks.owner_id = $1 \
                   AND remarks.friend_id = users.id \
                 WHERE LOWER(users.username) = LOWER($2) \
                   AND NOT EXISTS (SELECT 1 FROM user_blocks WHERE \
                     (blocker_id = $1 AND blocked_id = users.id) OR \
                     (blocker_id = users.id AND blocked_id = $1)) \
                 LIMIT 1",
            )
            .bind(viewer_id)
            .bind(username)
            .fetch_optional(pool)
            .await
        })
    }
}

pub async fn check_username(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Query(query): Query<UsernameCheckQuery>,
) -> Result<Json<UsernameCheckResponse>, StatusCode> {
    let viewer_id = if let Some(token) = optional_bearer_token(&headers) {
        state
            .session_user(token)
            .await
            .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
            .map(|u| u.id)
    } else {
        None
    };
    let normalized = match normalize_new_username(&query.username) {
        Ok(name) => name,
        Err(reason) => {
            return Ok(Json(UsernameCheckResponse {
                available: false,
                normalized: query.username.trim().trim_start_matches('@').to_owned(),
                reason: Some(reason.to_owned()),
            }));
        }
    };
    let taken = state
        .username_taken_by_other(&normalized, viewer_id)
        .await
        .map_err(|error| {
            tracing::error!("check username availability failed: {error}");
            StatusCode::INTERNAL_SERVER_ERROR
        })?;
    Ok(Json(UsernameCheckResponse {
        available: !taken,
        normalized,
        reason: taken.then(|| "taken".to_owned()),
    }))
}

pub async fn update_username(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Json(request): Json<UpdateUsernameRequest>,
) -> Result<Json<User>, StatusCode> {
    let user = session_user(&state, &headers).await?;
    let normalized =
        normalize_new_username(&request.username).map_err(|_| StatusCode::BAD_REQUEST)?;
    if normalized == user.username {
        return Ok(Json(user));
    }
    let taken = state
        .username_taken_by_other(&normalized, Some(user.id))
        .await
        .map_err(|error| {
            tracing::error!("check username conflict failed: {error}");
            StatusCode::INTERNAL_SERVER_ERROR
        })?;
    if taken {
        return Err(StatusCode::CONFLICT);
    }
    let updated = match state.update_account_username(user.id, &normalized).await {
        Ok(Some(updated)) => updated,
        Ok(None) => return Err(StatusCode::UNAUTHORIZED),
        Err(sqlx::Error::Database(error)) if error.is_unique_violation() => {
            return Err(StatusCode::CONFLICT);
        }
        Err(error) => {
            tracing::error!("update username failed: {error}");
            return Err(StatusCode::INTERNAL_SERVER_ERROR);
        }
    };
    state.publish_member_profile(&updated).await;
    Ok(Json(updated))
}

pub async fn lookup_by_username(
    State(state): State<SharedState>,
    Path(username): Path<String>,
    headers: HeaderMap,
) -> Result<Json<SocialUser>, StatusCode> {
    let token = bearer_token(&headers)?;
    let viewer = state
        .session_user(token)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
        .ok_or(StatusCode::UNAUTHORIZED)?;
    let clean = username.trim().trim_start_matches('@');
    if clean.is_empty() || clean.chars().count() > 64 {
        return Err(StatusCode::BAD_REQUEST);
    }
    let found = state
        .lookup_social_user_by_username(viewer.id, clean)
        .await
        .map_err(|error| {
            tracing::error!("lookup user by username failed: {error}");
            StatusCode::INTERNAL_SERVER_ERROR
        })?
        .ok_or(StatusCode::NOT_FOUND)?;
    Ok(Json(found))
}

pub async fn list_my_invitations(
    State(state): State<SharedState>,
    headers: HeaderMap,
) -> Result<Json<Vec<PendingGroupInvitation>>, StatusCode> {
    let user = session_user(&state, &headers).await?;
    state
        .user_pending_invitations(user.id)
        .await
        .map(Json)
        .map_err(|error| {
            tracing::error!("list user invitations failed: {error}");
            StatusCode::INTERNAL_SERVER_ERROR
        })
}

pub async fn decline_my_invitation(
    State(state): State<SharedState>,
    Path(room_id): Path<Uuid>,
    headers: HeaderMap,
) -> Result<StatusCode, StatusCode> {
    let user = session_user(&state, &headers).await?;
    let removed = state
        .decline_chat_invitation(room_id, user.id)
        .await
        .map_err(|error| {
            tracing::error!("decline chat invitation failed: {error}");
            StatusCode::INTERNAL_SERVER_ERROR
        })?;
    if removed {
        Ok(StatusCode::NO_CONTENT)
    } else {
        Err(StatusCode::NOT_FOUND)
    }
}
