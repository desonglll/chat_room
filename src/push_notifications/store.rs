use chrono::{Duration, Utc};
use uuid::Uuid;

use super::models::{
    ClaimedPushJob, PushDetailLevel, PushSubscriptionView, PushTransport,
    SavePushSubscriptionRequest,
};
use crate::state::{with_pool, AppState};

impl AppState {
    pub(crate) async fn save_push_subscription(
        &self,
        user_id: Uuid,
        request: &SavePushSubscriptionRequest,
    ) -> Result<Option<PushSubscriptionView>, sqlx::Error> {
        let id = Uuid::new_v4().to_string();
        let now = Utc::now();
        let level = request.resolved_detail_level();
        let show_details = level.shows_details();
        with_pool!(self, |pool| {
            sqlx::query_as(
                "INSERT INTO push_subscriptions \
                 (id, user_id, endpoint, p256dh, auth, show_details, detail_level, created_at, updated_at) \
                 VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $8) \
                 ON CONFLICT(endpoint) DO UPDATE SET \
                   user_id = excluded.user_id, p256dh = excluded.p256dh, auth = excluded.auth, \
                   show_details = excluded.show_details, detail_level = excluded.detail_level, \
                   updated_at = excluded.updated_at \
                 WHERE push_subscriptions.user_id = excluded.user_id OR \
                   (push_subscriptions.p256dh = excluded.p256dh AND \
                    push_subscriptions.auth = excluded.auth) \
                 RETURNING id, show_details, detail_level, created_at, updated_at",
            )
            .bind(id)
            .bind(user_id)
            .bind(&request.endpoint)
            .bind(&request.keys.p256dh)
            .bind(&request.keys.auth)
            .bind(show_details)
            .bind(level.as_str())
            .bind(now)
            .fetch_optional(pool)
            .await
        })
    }

    pub(crate) async fn save_native_push_subscription(
        &self,
        user_id: Uuid,
        transport: PushTransport,
        token: &str,
        platform: &str,
        level: PushDetailLevel,
    ) -> Result<Option<PushSubscriptionView>, sqlx::Error> {
        let id = Uuid::new_v4().to_string();
        let now = Utc::now();
        let endpoint = transport.canonical_endpoint(token);
        let show_details = level.shows_details();
        with_pool!(self, |pool| {
            sqlx::query_as(
                "INSERT INTO push_subscriptions \
                 (id, user_id, endpoint, p256dh, auth, show_details, detail_level, transport, device_platform, created_at, updated_at) \
                 VALUES ($1, $2, $3, '', '', $4, $5, $6, $7, $8, $8) \
                 ON CONFLICT(endpoint) DO UPDATE SET \
                   user_id = excluded.user_id, show_details = excluded.show_details, \
                   detail_level = excluded.detail_level, device_platform = excluded.device_platform, \
                   updated_at = excluded.updated_at \
                 WHERE push_subscriptions.transport = excluded.transport \
                 RETURNING id, show_details, detail_level, created_at, updated_at",
            )
            .bind(id)
            .bind(user_id)
            .bind(&endpoint)
            .bind(show_details)
            .bind(level.as_str())
            .bind(transport.as_str())
            .bind(platform)
            .bind(now)
            .fetch_optional(pool)
            .await
        })
    }

    pub(crate) async fn update_push_subscription_detail(
        &self,
        user_id: Uuid,
        endpoint: &str,
        level: PushDetailLevel,
    ) -> Result<Option<PushSubscriptionView>, sqlx::Error> {
        let now = Utc::now();
        with_pool!(self, |pool| {
            sqlx::query_as(
                "UPDATE push_subscriptions \
                 SET show_details = $1, detail_level = $2, updated_at = $3 \
                 WHERE user_id = $4 AND endpoint = $5 \
                 RETURNING id, show_details, detail_level, created_at, updated_at",
            )
            .bind(level.shows_details())
            .bind(level.as_str())
            .bind(now)
            .bind(user_id)
            .bind(endpoint)
            .fetch_optional(pool)
            .await
        })
    }

    pub(crate) async fn inspect_push_subscription(
        &self,
        user_id: Uuid,
        endpoint: &str,
    ) -> Result<Option<PushDetailLevel>, sqlx::Error> {
        let row: Option<String> = with_pool!(self, |pool| {
            sqlx::query_scalar(
                "SELECT detail_level FROM push_subscriptions \
                 WHERE user_id = $1 AND endpoint = $2",
            )
            .bind(user_id)
            .bind(endpoint)
            .fetch_optional(pool)
            .await
        })?;
        Ok(row.as_deref().map(PushDetailLevel::from_db))
    }

    pub(crate) async fn user_push_targets(
        &self,
        user_id: Uuid,
        endpoint: Option<&str>,
    ) -> Result<Vec<ClaimedPushJob>, sqlx::Error> {
        with_pool!(self, |pool| {
            sqlx::query_as(
                "SELECT id, id AS notification_id, id AS subscription_id, user_id AS recipient_id, \
                   transport, endpoint, p256dh, auth, detail_level, 0 AS attempts \
                 FROM push_subscriptions \
                 WHERE user_id = $1 AND ($2 IS NULL OR endpoint = $2) \
                 ORDER BY updated_at DESC",
            )
            .bind(user_id)
            .bind(endpoint)
            .fetch_all(pool)
            .await
        })
    }

    pub(crate) async fn delete_push_subscription(
        &self,
        user_id: Uuid,
        endpoint: &str,
    ) -> Result<bool, sqlx::Error> {
        with_pool!(self, |pool| {
            sqlx::query("DELETE FROM push_subscriptions WHERE user_id = $1 AND endpoint = $2")
                .bind(user_id)
                .bind(endpoint)
                .execute(pool)
                .await
                .map(|result| result.rows_affected() > 0)
        })
    }

    pub(crate) async fn claim_push_jobs(
        &self,
        limit: i64,
    ) -> Result<(String, Vec<ClaimedPushJob>), sqlx::Error> {
        let now = Utc::now();
        let stale_before = now - Duration::minutes(2);
        let claim_token = Uuid::new_v4().to_string();
        with_pool!(self, |pool| {
            sqlx::query(
                "UPDATE push_delivery_jobs SET claimed_at = $1, claim_token = $2 \
                 WHERE id IN (SELECT id FROM push_delivery_jobs \
                   WHERE next_attempt_at <= $1 AND (claimed_at IS NULL OR claimed_at < $3) \
                   ORDER BY next_attempt_at, created_at LIMIT $4) \
                 AND (claimed_at IS NULL OR claimed_at < $3)",
            )
            .bind(now)
            .bind(&claim_token)
            .bind(stale_before)
            .bind(limit)
            .execute(pool)
            .await
            .map(|_| ())
        })?;
        let jobs = with_pool!(self, |pool| {
            sqlx::query_as(
                "SELECT job.id, job.notification_id, job.subscription_id, \
                   notification.recipient_id, subscription.transport, subscription.endpoint, \
                   subscription.p256dh, subscription.auth, subscription.detail_level, job.attempts \
                 FROM push_delivery_jobs AS job \
                 JOIN notifications AS notification ON notification.id = job.notification_id \
                 JOIN push_subscriptions AS subscription ON subscription.id = job.subscription_id \
                 WHERE job.claim_token = $1 ORDER BY job.created_at",
            )
            .bind(&claim_token)
            .fetch_all(pool)
            .await
        })?;
        Ok((claim_token, jobs))
    }

    pub(crate) async fn complete_push_job(
        &self,
        job_id: &str,
        claim_token: &str,
    ) -> Result<(), sqlx::Error> {
        with_pool!(self, |pool| {
            sqlx::query("DELETE FROM push_delivery_jobs WHERE id = $1 AND claim_token = $2")
                .bind(job_id)
                .bind(claim_token)
                .execute(pool)
                .await
                .map(|_| ())
        })
    }

    pub(crate) async fn expire_push_subscription(
        &self,
        subscription_id: &str,
    ) -> Result<(), sqlx::Error> {
        with_pool!(self, |pool| {
            sqlx::query("DELETE FROM push_subscriptions WHERE id = $1")
                .bind(subscription_id)
                .execute(pool)
                .await
                .map(|_| ())
        })
    }

    pub(crate) async fn retry_push_job(
        &self,
        job: &ClaimedPushJob,
        claim_token: &str,
        max_attempts: i32,
    ) -> Result<(), sqlx::Error> {
        let attempts = job.attempts.saturating_add(1);
        if attempts >= max_attempts {
            return self.complete_push_job(&job.id, claim_token).await;
        }
        let delay_seconds = 2_i64.saturating_pow(attempts as u32).min(300);
        let next_attempt_at = Utc::now() + Duration::seconds(delay_seconds);
        with_pool!(self, |pool| {
            sqlx::query(
                "UPDATE push_delivery_jobs SET attempts = $1, next_attempt_at = $2, \
                   claimed_at = NULL, claim_token = NULL WHERE id = $3 AND claim_token = $4",
            )
            .bind(attempts)
            .bind(next_attempt_at)
            .bind(&job.id)
            .bind(claim_token)
            .execute(pool)
            .await
            .map(|_| ())
        })
    }

    /// TG-508: whether a chat event may push to `recipient_id` — the one rule in
    /// `notifications::exceptions::decide` (timed mute, exception, level, type default).
    /// Delivery itself uses `chat_push_decision` (it needs the preview and sound too).
    #[cfg(test)]
    pub(crate) async fn chat_allows_push(
        &self,
        recipient_id: Uuid,
        room_id: Uuid,
        mentions_only_event: bool,
    ) -> Result<bool, sqlx::Error> {
        Ok(self
            .chat_push_decision(recipient_id, room_id, mentions_only_event)
            .await?
            .is_some_and(|decision| decision.deliver))
    }
}
