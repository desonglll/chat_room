//! Extended platform telemetry for the Ant Design admin dashboard:
//! storage breakdown by MIME category, push transport telemetry, AI 24h KPIs, and 7-day trends.

use axum::{
    extract::State,
    http::{HeaderMap, StatusCode},
    Json,
};
use chrono::{Duration, Utc};
use serde::Serialize;
use sqlx::FromRow;
use utoipa::ToSchema;

use crate::{
    admin::access::require_admin,
    ai::AiRuntimeStatus,
    state::{with_pool, SharedState},
};

#[derive(Debug, Serialize, ToSchema, FromRow)]
pub struct StorageCategoryItem {
    pub category: String,
    pub count: i64,
    pub bytes: i64,
}

#[derive(Debug, Serialize, ToSchema, FromRow)]
pub struct PushTransportItem {
    pub transport: String,
    pub device_platform: String,
    pub count: i64,
}

#[derive(Debug, Serialize, ToSchema, FromRow)]
pub struct PushQueueStats {
    pub pending_delivery_jobs: i64,
    pub pending_message_jobs: i64,
    pub total_subscriptions: i64,
}

#[derive(Debug, Serialize, ToSchema)]
pub struct AiTelemetrySummary {
    pub gateway_status: AiRuntimeStatus,
    pub provider: String,
    pub chat_model: String,
    pub fast_model: String,
    pub total_runs_24h: i64,
    pub failed_runs_24h: i64,
    pub total_tokens_24h: i64,
    pub total_cost_micros_24h: i64,
    pub analyzed_chats: i64,
    pub active_insights: i64,
}

#[derive(Debug, Serialize, ToSchema, FromRow)]
pub struct DailyActivityPoint {
    pub day: String,
    pub messages: i64,
    pub new_users: i64,
    pub ai_runs: i64,
}

#[derive(Debug, Serialize, ToSchema, FromRow)]
pub struct TopAiUserItem {
    pub username: String,
    pub runs: i64,
    pub total_tokens: i64,
    pub estimated_cost_micros: i64,
}

#[derive(Debug, Serialize, ToSchema)]
pub struct PlatformTelemetry {
    pub storage_by_category: Vec<StorageCategoryItem>,
    pub push_by_transport: Vec<PushTransportItem>,
    pub push_queue: PushQueueStats,
    pub ai_summary: AiTelemetrySummary,
    pub activity_7d: Vec<DailyActivityPoint>,
    pub top_ai_users: Vec<TopAiUserItem>,
}

#[derive(FromRow)]
struct Ai24hRow {
    total_runs_24h: i64,
    failed_runs_24h: i64,
    total_tokens_24h: i64,
    total_cost_micros_24h: i64,
    analyzed_chats: i64,
    active_insights: i64,
}

pub async fn platform_telemetry(
    State(state): State<SharedState>,
    headers: HeaderMap,
) -> Result<Json<PlatformTelemetry>, StatusCode> {
    require_admin(&state, &headers).await?;
    let now = Utc::now();
    let since_24h = now - Duration::hours(24);
    let since_7d = now - Duration::days(7);

    let (storage_by_category, push_by_transport, push_queue, ai_row, top_ai_users, activity_7d) =
        async {
            with_pool!(state.as_ref(), |pool| {
            let storage: Vec<StorageCategoryItem> = sqlx::query_as(
                "SELECT CASE \
                    WHEN LOWER(mime_type) LIKE 'image/%' THEN 'image' \
                    WHEN LOWER(mime_type) LIKE 'video/%' THEN 'video' \
                    WHEN LOWER(mime_type) LIKE 'audio/%' THEN 'audio' \
                    WHEN LOWER(mime_type) LIKE 'application/pdf%' OR LOWER(mime_type) LIKE 'text/%' THEN 'document' \
                    ELSE 'other' END AS category, \
                  CAST(COUNT(*) AS BIGINT) AS count, \
                  CAST(COALESCE(SUM(size_bytes), 0) AS BIGINT) AS bytes \
                 FROM attachments GROUP BY category ORDER BY bytes DESC",
            )
            .fetch_all(pool)
            .await?;

            let push_transports: Vec<PushTransportItem> = sqlx::query_as(
                "SELECT transport, device_platform, CAST(COUNT(*) AS BIGINT) AS count \
                 FROM push_subscriptions GROUP BY transport, device_platform ORDER BY count DESC",
            )
            .fetch_all(pool)
            .await?;

            let push_queue: PushQueueStats = sqlx::query_as(
                "SELECT \
                  CAST((SELECT COUNT(*) FROM push_delivery_jobs) AS BIGINT) AS pending_delivery_jobs, \
                  CAST((SELECT COUNT(*) FROM push_message_jobs) AS BIGINT) AS pending_message_jobs, \
                  CAST((SELECT COUNT(*) FROM push_subscriptions) AS BIGINT) AS total_subscriptions",
            )
            .fetch_one(pool)
            .await?;

            let ai_row: Ai24hRow = sqlx::query_as(
                "SELECT \
                  CAST((SELECT COUNT(*) FROM ai_usage_records WHERE created_at >= $1) AS BIGINT) AS total_runs_24h, \
                  CAST((SELECT COUNT(*) FROM ai_usage_records WHERE created_at >= $1 AND status = 'failed') AS BIGINT) AS failed_runs_24h, \
                  CAST(COALESCE((SELECT SUM(total_tokens) FROM ai_usage_records WHERE created_at >= $1), 0) AS BIGINT) AS total_tokens_24h, \
                  CAST(COALESCE((SELECT SUM(estimated_cost_micros) FROM ai_usage_records WHERE created_at >= $1), 0) AS BIGINT) AS total_cost_micros_24h, \
                  CAST((SELECT COUNT(*) FROM chat_memory_snapshots) AS BIGINT) AS analyzed_chats, \
                  CAST((SELECT COUNT(*) FROM chat_ai_insights WHERE status = 'active') AS BIGINT) AS active_insights",
            )
            .bind(since_24h)
            .fetch_one(pool)
            .await?;

            let top_ai: Vec<TopAiUserItem> = sqlx::query_as(
                "SELECT COALESCE(u.username, 'system') AS username, \
                  CAST(COUNT(*) AS BIGINT) AS runs, \
                  CAST(COALESCE(SUM(r.total_tokens), 0) AS BIGINT) AS total_tokens, \
                  CAST(COALESCE(SUM(r.estimated_cost_micros), 0) AS BIGINT) AS estimated_cost_micros \
                 FROM ai_usage_records r \
                 LEFT JOIN users u ON u.id = r.user_id \
                 WHERE r.created_at >= $1 \
                 GROUP BY COALESCE(u.username, 'system') \
                 ORDER BY total_tokens DESC LIMIT 10",
            )
            .bind(since_7d)
            .fetch_all(pool)
            .await?;

            let mut trend = Vec::with_capacity(7);
            for offset in (0..7).rev() {
                let day_start = (now - Duration::days(offset))
                    .date_naive()
                    .and_hms_opt(0, 0, 0)
                    .unwrap()
                    .and_utc();
                let day_end = day_start + Duration::days(1);
                let msgs: i64 = sqlx::query_scalar(
                    "SELECT CAST(COUNT(*) AS BIGINT) FROM messages WHERE created_at >= $1 AND created_at < $2 AND recalled_at IS NULL",
                )
                .bind(day_start)
                .bind(day_end)
                .fetch_one(pool)
                .await?;
                let new_u: i64 = sqlx::query_scalar(
                    "SELECT CAST(COUNT(*) AS BIGINT) FROM users WHERE created_at >= $1 AND created_at < $2",
                )
                .bind(day_start)
                .bind(day_end)
                .fetch_one(pool)
                .await?;
                let runs: i64 = sqlx::query_scalar(
                    "SELECT CAST(COUNT(*) AS BIGINT) FROM ai_usage_records WHERE created_at >= $1 AND created_at < $2",
                )
                .bind(day_start)
                .bind(day_end)
                .fetch_one(pool)
                .await?;
                trend.push(DailyActivityPoint {
                    day: day_start.format("%m-%d").to_string(),
                    messages: msgs,
                    new_users: new_u,
                    ai_runs: runs,
                });
            }

            Ok::<_, sqlx::Error>((storage, push_transports, push_queue, ai_row, top_ai, trend))
            })
        }
        .await
        .map_err(|err| {
            tracing::error!("admin platform_telemetry failed: {err}");
            StatusCode::INTERNAL_SERVER_ERROR
        })?;

    let gw = state.ai_gateway_snapshot();
    Ok(Json(PlatformTelemetry {
        storage_by_category,
        push_by_transport,
        push_queue,
        ai_summary: AiTelemetrySummary {
            gateway_status: gw.status(),
            provider: gw.settings.provider,
            chat_model: gw.settings.chat_model,
            fast_model: gw.settings.fast_model,
            total_runs_24h: ai_row.total_runs_24h,
            failed_runs_24h: ai_row.failed_runs_24h,
            total_tokens_24h: ai_row.total_tokens_24h,
            total_cost_micros_24h: ai_row.total_cost_micros_24h,
            analyzed_chats: ai_row.analyzed_chats,
            active_insights: ai_row.active_insights,
        },
        activity_7d,
        top_ai_users,
    }))
}
