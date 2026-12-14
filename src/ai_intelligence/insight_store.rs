//! Database storage for `chat_ai_insights`.

use chrono::{DateTime, Utc};
use sqlx::FromRow;
use uuid::Uuid;

use super::models::ChatAiInsightView;
use crate::state::{with_pool, AppState};

#[derive(FromRow)]
struct InsightRow {
    id: Uuid,
    room_id: Uuid,
    kind: String,
    title: String,
    body: String,
    suggested_prompts_json: String,
    source_message_ids_json: String,
    confidence: f64,
    status: String,
    triggered_by: String,
    created_at: DateTime<Utc>,
}

impl InsightRow {
    fn into_view(self) -> ChatAiInsightView {
        ChatAiInsightView {
            id: self.id,
            room_id: self.room_id,
            kind: self.kind,
            title: self.title,
            body: self.body,
            suggested_prompts: serde_json::from_str(&self.suggested_prompts_json)
                .unwrap_or_default(),
            source_message_ids: serde_json::from_str(&self.source_message_ids_json)
                .unwrap_or_default(),
            confidence: self.confidence,
            status: self.status,
            triggered_by: self.triggered_by,
            created_at: self.created_at,
        }
    }
}

pub(crate) async fn last_insight_created_at(
    state: &AppState,
    room_id: Uuid,
) -> Option<DateTime<Utc>> {
    with_pool!(state, |pool| {
        sqlx::query_scalar("SELECT MAX(created_at) FROM chat_ai_insights WHERE room_id = $1")
            .bind(room_id)
            .fetch_optional(pool)
            .await
    })
    .unwrap_or(None)
    .flatten()
}

pub(crate) async fn insert_insight(
    state: &AppState,
    insight: &ChatAiInsightView,
) -> Result<(), sqlx::Error> {
    let prompts_json =
        serde_json::to_string(&insight.suggested_prompts).unwrap_or_else(|_| "[]".into());
    let sources_json =
        serde_json::to_string(&insight.source_message_ids).unwrap_or_else(|_| "[]".into());
    with_pool!(state, |pool| {
        sqlx::query(
            "INSERT INTO chat_ai_insights \
             (id, room_id, kind, title, body, suggested_prompts_json, source_message_ids_json, \
              confidence, status, triggered_by, created_at) \
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)",
        )
        .bind(insight.id)
        .bind(insight.room_id)
        .bind(&insight.kind)
        .bind(&insight.title)
        .bind(&insight.body)
        .bind(&prompts_json)
        .bind(&sources_json)
        .bind(insight.confidence)
        .bind(&insight.status)
        .bind(&insight.triggered_by)
        .bind(insight.created_at)
        .execute(pool)
        .await
        .map(|_| ())
    })
}

pub(crate) async fn list_active_insights(
    state: &AppState,
    room_id: Uuid,
    limit: i64,
) -> Result<Vec<ChatAiInsightView>, sqlx::Error> {
    let rows: Vec<InsightRow> = with_pool!(state, |pool| {
        sqlx::query_as(
            "SELECT id, room_id, kind, title, body, suggested_prompts_json, \
             source_message_ids_json, confidence, status, triggered_by, created_at \
             FROM chat_ai_insights WHERE room_id = $1 AND status = 'active' \
             ORDER BY created_at DESC LIMIT $2",
        )
        .bind(room_id)
        .bind(limit.clamp(1, 20))
        .fetch_all(pool)
        .await
    })?;
    Ok(rows.into_iter().map(InsightRow::into_view).collect())
}

pub(crate) async fn dismiss_insight(
    state: &AppState,
    room_id: Uuid,
    insight_id: Uuid,
) -> Result<bool, sqlx::Error> {
    with_pool!(state, |pool| {
        sqlx::query(
            "UPDATE chat_ai_insights SET status = 'dismissed', dismissed_at = $1 \
             WHERE id = $2 AND room_id = $3",
        )
        .bind(Utc::now())
        .bind(insight_id)
        .bind(room_id)
        .execute(pool)
        .await
        .map(|r| r.rows_affected() > 0)
    })
}
