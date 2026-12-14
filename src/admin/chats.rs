//! System administrator all-chats governance: directory, soft-delete, and restore.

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
    models::Chat,
    state::{with_pool, SharedState, SELECT_CHATS},
};

#[derive(Default, Deserialize)]
pub struct AdminChatsQuery {
    #[serde(default)]
    pub search: String,
    #[serde(default)]
    pub chat_type: String, // "all" | "direct" | "group" | "channel"
    #[serde(default)]
    pub status: String, // "all" | "active" | "locked" | "deleted"
    pub page: Option<i64>,
    pub page_size: Option<i64>,
}

#[derive(Debug, Serialize, ToSchema, FromRow)]
pub struct AdminChatItem {
    pub id: Uuid,
    pub title: String,
    pub chat_type: String,
    pub username: Option<String>,
    pub creator_username: Option<String>,
    pub member_count: i64,
    pub message_count: i64,
    pub attachment_bytes: i64,
    pub is_locked: bool,
    pub locked_at: Option<DateTime<Utc>>,
    pub lock_scope: Option<String>,
    pub deleted_at: Option<DateTime<Utc>>,
    pub ai_policy_mode: String,
    pub last_message_at: Option<DateTime<Utc>>,
    pub created_at: DateTime<Utc>,
}

#[derive(Debug, Serialize, ToSchema)]
pub struct AdminChatsPage {
    pub total: i64,
    pub page: i64,
    pub page_size: i64,
    pub items: Vec<AdminChatItem>,
}

pub async fn list_chats(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Query(query): Query<AdminChatsQuery>,
) -> Result<Json<AdminChatsPage>, StatusCode> {
    require_admin(&state, &headers).await?;
    let page = query.page.unwrap_or(1).max(1);
    let page_size = query.page_size.unwrap_or(20).clamp(1, 100);
    let offset = (page - 1) * page_size;
    let search_pattern = format!("%{}%", query.search.trim().to_lowercase());
    let chat_type = query.chat_type.trim().to_lowercase();
    let status = query.status.trim().to_lowercase();

    let (total, items): (i64, Vec<AdminChatItem>) = async {
        with_pool!(state.as_ref(), |pool| {
            let total: i64 = sqlx::query_scalar(
                "SELECT CAST(COUNT(*) AS BIGINT) FROM chats c \
                 WHERE (LOWER(c.title) LIKE $1 OR LOWER(COALESCE(c.username, '')) LIKE $1) \
                   AND ($2 = '' OR $2 = 'all' OR LOWER(c.chat_type) = $2) \
                   AND ($3 = '' OR $3 = 'all' \
                     OR ($3 = 'active' AND c.deleted_at IS NULL AND c.locked_at IS NULL) \
                     OR ($3 = 'locked' AND c.deleted_at IS NULL AND c.locked_at IS NOT NULL) \
                     OR ($3 = 'deleted' AND c.deleted_at IS NOT NULL))",
            )
            .bind(&search_pattern)
            .bind(&chat_type)
            .bind(&status)
            .fetch_one(pool)
            .await?;

            let items: Vec<AdminChatItem> = sqlx::query_as(
                "SELECT c.id, c.title, c.chat_type, c.username, \
                  u.username AS creator_username, \
                  CAST((SELECT COUNT(*) FROM chat_members cm WHERE cm.room_id = c.id AND cm.status = 'active') AS BIGINT) AS member_count, \
                  CAST((SELECT COUNT(*) FROM messages m WHERE m.room_id = c.id AND m.recalled_at IS NULL) AS BIGINT) AS message_count, \
                  CAST(COALESCE((SELECT SUM(a.size_bytes) FROM attachments a WHERE a.room_id = c.id), 0) AS BIGINT) AS attachment_bytes, \
                  (c.locked_at IS NOT NULL) AS is_locked, c.locked_at, c.lock_scope, c.deleted_at, \
                  COALESCE((SELECT p.mode FROM room_ai_policies p WHERE p.room_id = c.id), 'members') AS ai_policy_mode, \
                  (SELECT MAX(m.created_at) FROM messages m WHERE m.room_id = c.id AND m.recalled_at IS NULL) AS last_message_at, \
                  c.created_at \
                 FROM chats c \
                 LEFT JOIN users u ON u.id = c.creator_user_id \
                 WHERE (LOWER(c.title) LIKE $1 OR LOWER(COALESCE(c.username, '')) LIKE $1) \
                   AND ($2 = '' OR $2 = 'all' OR LOWER(c.chat_type) = $2) \
                   AND ($3 = '' OR $3 = 'all' \
                     OR ($3 = 'active' AND c.deleted_at IS NULL AND c.locked_at IS NULL) \
                     OR ($3 = 'locked' AND c.deleted_at IS NULL AND c.locked_at IS NOT NULL) \
                     OR ($3 = 'deleted' AND c.deleted_at IS NOT NULL)) \
                 ORDER BY c.created_at DESC \
                 LIMIT $4 OFFSET $5",
            )
            .bind(&search_pattern)
            .bind(&chat_type)
            .bind(&status)
            .bind(page_size)
            .bind(offset)
            .fetch_all(pool)
            .await?;
            Ok::<_, sqlx::Error>((total, items))
        })
    }
    .await
    .map_err(|err| {
        tracing::error!("admin list_chats failed: {err}");
        StatusCode::INTERNAL_SERVER_ERROR
    })?;

    Ok(Json(AdminChatsPage {
        total,
        page,
        page_size,
        items,
    }))
}

pub async fn soft_delete_chat(
    State(state): State<SharedState>,
    Path(chat_id): Path<Uuid>,
    headers: HeaderMap,
) -> Result<StatusCode, StatusCode> {
    let admin = require_admin(&state, &headers).await?;
    let affected = with_pool!(state.as_ref(), |pool| {
        sqlx::query("UPDATE chats SET deleted_at = $1 WHERE id = $2 AND deleted_at IS NULL")
            .bind(Utc::now())
            .bind(chat_id)
            .execute(pool)
            .await
            .map(|r| r.rows_affected())
    })
    .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
    if affected == 0 {
        return Err(StatusCode::NOT_FOUND);
    }
    state
        .remove_cached_chat(chat_id, "Chat removed by administrator")
        .await;
    let _ = state
        .record_audit_event(
            AuditEventDraft::system(&admin, "admin.chat_deleted").target("chat", chat_id),
        )
        .await;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn restore_chat(
    State(state): State<SharedState>,
    Path(chat_id): Path<Uuid>,
    headers: HeaderMap,
) -> Result<StatusCode, StatusCode> {
    let admin = require_admin(&state, &headers).await?;
    let affected = with_pool!(state.as_ref(), |pool| {
        sqlx::query("UPDATE chats SET deleted_at = NULL WHERE id = $1 AND deleted_at IS NOT NULL")
            .bind(chat_id)
            .execute(pool)
            .await
            .map(|r| r.rows_affected())
    })
    .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
    if affected == 0 {
        return Err(StatusCode::NOT_FOUND);
    }
    let query_sql = format!("{SELECT_CHATS} AND id = $1");
    let loaded: Option<Chat> = with_pool!(state.as_ref(), |pool| {
        sqlx::query_as(&query_sql)
            .bind(chat_id)
            .fetch_optional(pool)
            .await
    })
    .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
    if let Some(chat) = loaded {
        state.cache_inserted_chat(chat).await;
    }
    let _ = state
        .record_audit_event(
            AuditEventDraft::system(&admin, "admin.chat_restored").target("chat", chat_id),
        )
        .await;
    Ok(StatusCode::NO_CONTENT)
}
