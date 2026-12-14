//! System administrator user directory, account suspension, session revocation, and invite management.

use std::collections::HashSet;

use axum::{
    extract::{Path, Query, State},
    http::{HeaderMap, StatusCode},
    Json,
};
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use sqlx::FromRow;
use utoipa::ToSchema;
use uuid::Uuid;

use crate::{
    admin::access::require_admin,
    audit::AuditEventDraft,
    state::{with_pool, SharedState},
};

#[derive(Default, Deserialize)]
pub struct AdminUsersQuery {
    #[serde(default)]
    pub search: String,
    #[serde(default)]
    pub status: String, // "all" | "active" | "disabled" | "admin"
    pub page: Option<i64>,
    pub page_size: Option<i64>,
}

#[derive(Debug, Serialize, ToSchema)]
pub struct AdminUserItem {
    pub id: Uuid,
    pub username: String,
    pub display_name: String,
    pub avatar_emoji: String,
    pub is_admin: bool,
    pub has_two_factor: bool,
    pub is_online: bool,
    pub disabled_at: Option<DateTime<Utc>>,
    pub disabled_reason: String,
    pub active_sessions: i64,
    pub message_count: i64,
    pub chat_count: i64,
    pub created_at: DateTime<Utc>,
}

#[derive(Debug, Serialize, ToSchema)]
pub struct AdminUsersPage {
    pub total: i64,
    pub page: i64,
    pub page_size: i64,
    pub items: Vec<AdminUserItem>,
}

#[derive(Debug, Deserialize, ToSchema)]
pub struct UpdateUserStatusRequest {
    pub disabled: bool,
    #[serde(default)]
    pub reason: String,
}

#[derive(Debug, Serialize, ToSchema)]
pub struct RevokeSessionsResponse {
    pub revoked_sessions: u64,
}

#[derive(Debug, Serialize, ToSchema, FromRow)]
pub struct AdminInviteItem {
    pub token_hash: String,
    pub expires_at: DateTime<Utc>,
    pub used_at: Option<DateTime<Utc>>,
    pub used_by_username: Option<String>,
    pub created_by_username: Option<String>,
    pub created_at: DateTime<Utc>,
}

#[derive(FromRow)]
struct UserRow {
    id: Uuid,
    username: String,
    display_name: String,
    avatar_emoji: String,
    is_admin: bool,
    has_two_factor: bool,
    disabled_at: Option<DateTime<Utc>>,
    disabled_reason: String,
    active_sessions: i64,
    message_count: i64,
    chat_count: i64,
    created_at: DateTime<Utc>,
}

pub async fn list_users(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Query(query): Query<AdminUsersQuery>,
) -> Result<Json<AdminUsersPage>, StatusCode> {
    require_admin(&state, &headers).await?;
    let page = query.page.unwrap_or(1).max(1);
    let page_size = query.page_size.unwrap_or(20).clamp(1, 100);
    let offset = (page - 1) * page_size;
    let search_pattern = format!("%{}%", query.search.trim().to_lowercase());
    let status = query.status.trim().to_lowercase();
    let now = Utc::now();

    let (total, rows): (i64, Vec<UserRow>) = async {
        with_pool!(state.as_ref(), |pool| {
            let total: i64 = sqlx::query_scalar(
                "SELECT CAST(COUNT(*) AS BIGINT) FROM users u \
                 WHERE (LOWER(u.username) LIKE $1 OR LOWER(u.display_name) LIKE $1) \
                   AND ($2 = '' OR $2 = 'all' \
                     OR ($2 = 'active' AND u.disabled_at IS NULL) \
                     OR ($2 = 'disabled' AND u.disabled_at IS NOT NULL) \
                     OR ($2 = 'admin' AND EXISTS (SELECT 1 FROM system_admins sa WHERE sa.user_id = u.id)))",
            )
            .bind(&search_pattern)
            .bind(&status)
            .fetch_one(pool)
            .await?;

            let rows: Vec<UserRow> = sqlx::query_as(
                "SELECT u.id, u.username, u.display_name, u.avatar_emoji, \
                  EXISTS (SELECT 1 FROM system_admins sa WHERE sa.user_id = u.id) AS is_admin, \
                  EXISTS (SELECT 1 FROM two_factor_credentials t WHERE t.user_id = u.id) AS has_two_factor, \
                  u.disabled_at, u.disabled_reason, \
                  CAST((SELECT COUNT(*) FROM sessions s WHERE s.user_id = u.id AND s.expires_at > $3) AS BIGINT) AS active_sessions, \
                  CAST((SELECT COUNT(*) FROM messages m WHERE m.sender_id = u.id AND m.recalled_at IS NULL) AS BIGINT) AS message_count, \
                  CAST((SELECT COUNT(*) FROM chat_members cm WHERE cm.user_id = u.id AND cm.status = 'active') AS BIGINT) AS chat_count, \
                  u.created_at \
                 FROM users u \
                 WHERE (LOWER(u.username) LIKE $1 OR LOWER(u.display_name) LIKE $1) \
                   AND ($2 = '' OR $2 = 'all' \
                     OR ($2 = 'active' AND u.disabled_at IS NULL) \
                     OR ($2 = 'disabled' AND u.disabled_at IS NOT NULL) \
                     OR ($2 = 'admin' AND EXISTS (SELECT 1 FROM system_admins sa WHERE sa.user_id = u.id))) \
                 ORDER BY u.created_at DESC \
                 LIMIT $4 OFFSET $5",
            )
            .bind(&search_pattern)
            .bind(&status)
            .bind(now)
            .bind(page_size)
            .bind(offset)
            .fetch_all(pool)
            .await?;
            Ok::<_, sqlx::Error>((total, rows))
        })
    }
    .await
    .map_err(|err| {
        tracing::error!("admin list_users failed: {err}");
        StatusCode::INTERNAL_SERVER_ERROR
    })?;

    let online_ids: HashSet<Uuid> = {
        let members = state.members.read().await;
        members
            .values()
            .flat_map(|room| room.keys().copied())
            .collect()
    };

    let items = rows
        .into_iter()
        .map(|row| AdminUserItem {
            is_online: online_ids.contains(&row.id),
            id: row.id,
            username: row.username,
            display_name: row.display_name,
            avatar_emoji: row.avatar_emoji,
            is_admin: row.is_admin,
            has_two_factor: row.has_two_factor,
            disabled_at: row.disabled_at,
            disabled_reason: row.disabled_reason,
            active_sessions: row.active_sessions,
            message_count: row.message_count,
            chat_count: row.chat_count,
            created_at: row.created_at,
        })
        .collect();

    Ok(Json(AdminUsersPage {
        total,
        page,
        page_size,
        items,
    }))
}

pub async fn update_user_status(
    State(state): State<SharedState>,
    Path(user_id): Path<Uuid>,
    headers: HeaderMap,
    Json(req): Json<UpdateUserStatusRequest>,
) -> Result<StatusCode, (StatusCode, String)> {
    let admin = require_admin(&state, &headers)
        .await
        .map_err(|s| (s, "admin access required".into()))?;
    if admin.id == user_id && req.disabled {
        return Err((StatusCode::BAD_REQUEST, "不能禁用当前正在操作的管理员账号".into()));
    }
    let disabled_at = req.disabled.then(Utc::now);
    let reason: String = if req.disabled {
        req.reason.trim().chars().take(240).collect()
    } else {
        String::new()
    };

    let affected = with_pool!(state.as_ref(), |pool| {
        sqlx::query("UPDATE users SET disabled_at = $1, disabled_reason = $2 WHERE id = $3")
            .bind(disabled_at)
            .bind(&reason)
            .bind(user_id)
            .execute(pool)
            .await
            .map(|r| r.rows_affected())
    })
    .map_err(|err| (StatusCode::INTERNAL_SERVER_ERROR, err.to_string()))?;

    if affected == 0 {
        return Err((StatusCode::NOT_FOUND, "user not found".into()));
    }
    if req.disabled {
        let _ = revoke_all_sessions(&state, user_id).await;
    }
    let _ = state
        .record_audit_event(
            AuditEventDraft::system(
                &admin,
                if req.disabled {
                    "admin.user_disabled"
                } else {
                    "admin.user_enabled"
                },
            )
            .target("user", user_id)
            .detail("disabled", req.disabled)
            .detail("reason", &reason),
        )
        .await;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn revoke_user_sessions(
    State(state): State<SharedState>,
    Path(user_id): Path<Uuid>,
    headers: HeaderMap,
) -> Result<Json<RevokeSessionsResponse>, StatusCode> {
    let admin = require_admin(&state, &headers).await?;
    let count = revoke_all_sessions(&state, user_id)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
    let _ = state
        .record_audit_event(
            AuditEventDraft::system(&admin, "admin.user_sessions_revoked")
                .target("user", user_id)
                .detail("revoked_sessions", count),
        )
        .await;
    Ok(Json(RevokeSessionsResponse {
        revoked_sessions: count,
    }))
}

async fn revoke_all_sessions(state: &SharedState, user_id: Uuid) -> Result<u64, sqlx::Error> {
    let deleted = with_pool!(state.as_ref(), |pool| {
        sqlx::query("DELETE FROM sessions WHERE user_id = $1")
            .bind(user_id)
            .execute(pool)
            .await
            .map(|r| r.rows_affected())
    })?;
    state.invalidate_user_sessions(user_id).await;
    Ok(deleted)
}

pub async fn list_invites(
    State(state): State<SharedState>,
    headers: HeaderMap,
) -> Result<Json<Vec<AdminInviteItem>>, StatusCode> {
    require_admin(&state, &headers).await?;
    let items: Vec<AdminInviteItem> = with_pool!(state.as_ref(), |pool| {
        sqlx::query_as(
            "SELECT i.token_hash, i.expires_at, i.used_at, \
              ub.username AS used_by_username, cb.username AS created_by_username, i.created_at \
             FROM registration_invites i \
             LEFT JOIN users cb ON cb.id = i.created_by \
             LEFT JOIN users ub ON ub.id = i.used_by \
             ORDER BY i.created_at DESC LIMIT 100",
        )
        .fetch_all(pool)
        .await
    })
    .map_err(|err| {
        tracing::error!("admin list_invites failed: {err}");
        StatusCode::INTERNAL_SERVER_ERROR
    })?;
    Ok(Json(items))
}

pub async fn revoke_invite(
    State(state): State<SharedState>,
    Path(token_hash): Path<String>,
    headers: HeaderMap,
) -> Result<StatusCode, StatusCode> {
    require_admin(&state, &headers).await?;
    let affected = with_pool!(state.as_ref(), |pool| {
        sqlx::query("DELETE FROM registration_invites WHERE token_hash = $1 AND used_at IS NULL")
            .bind(&token_hash)
            .execute(pool)
            .await
            .map(|r| r.rows_affected())
    })
    .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
    if affected == 0 {
        return Err(StatusCode::NOT_FOUND);
    }
    Ok(StatusCode::NO_CONTENT)
}
