//! Queue claiming and delivery for ordinary chat message Web Push jobs (`push_message_jobs`).

use chrono::{Duration, Utc};
use uuid::Uuid;

use super::{
    delivery::{PushSendOutcome, PushSender},
    models::{ClaimedMessagePushJob, MessagePushContext, PushDetailLevel},
    payload::payload_for_message,
};
use crate::state::{with_pool, AppState};

impl AppState {
    pub(crate) async fn claim_push_message_jobs(
        &self,
        limit: i64,
    ) -> Result<(String, Vec<ClaimedMessagePushJob>), sqlx::Error> {
        let now = Utc::now();
        let stale_before = now - Duration::minutes(2);
        let claim_token = Uuid::new_v4().to_string();
        with_pool!(self, |pool| {
            sqlx::query(
                "UPDATE push_message_jobs SET claimed_at = $1, claim_token = $2 \
                 WHERE id IN (SELECT id FROM push_message_jobs \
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
                "SELECT job.id, job.message_id, job.subscription_id, job.recipient_id, \
                   subscription.transport, subscription.endpoint, subscription.p256dh, \
                   subscription.auth, subscription.detail_level, job.attempts \
                 FROM push_message_jobs AS job \
                 JOIN push_subscriptions AS subscription ON subscription.id = job.subscription_id \
                 WHERE job.claim_token = $1 ORDER BY job.created_at",
            )
            .bind(&claim_token)
            .fetch_all(pool)
            .await
        })?;
        Ok((claim_token, jobs))
    }

    pub(crate) async fn complete_push_message_job(
        &self,
        job_id: &str,
        claim_token: &str,
    ) -> Result<(), sqlx::Error> {
        with_pool!(self, |pool| {
            sqlx::query("DELETE FROM push_message_jobs WHERE id = $1 AND claim_token = $2")
                .bind(job_id)
                .bind(claim_token)
                .execute(pool)
                .await
                .map(|_| ())
        })
    }

    pub(crate) async fn retry_push_message_job(
        &self,
        job: &ClaimedMessagePushJob,
        claim_token: &str,
        max_attempts: i32,
    ) -> Result<(), sqlx::Error> {
        let attempts = job.attempts.saturating_add(1);
        if attempts >= max_attempts {
            return self.complete_push_message_job(&job.id, claim_token).await;
        }
        let delay_seconds = 2_i64.saturating_pow(attempts as u32).min(300);
        let next_attempt_at = Utc::now() + Duration::seconds(delay_seconds);
        with_pool!(self, |pool| {
            sqlx::query(
                "UPDATE push_message_jobs SET attempts = $1, next_attempt_at = $2, \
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

    pub(crate) async fn message_push_context(
        &self,
        message_id: Uuid,
    ) -> Result<Option<MessagePushContext>, sqlx::Error> {
        with_pool!(self, |pool| {
            sqlx::query_as(
                "SELECT m.id AS message_id, m.room_id, c.title AS chat_title, \
                   (dc.room_id IS NOT NULL) AS is_direct, \
                   COALESCE(NULLIF(u.display_name, ''), NULLIF(u.username, ''), m.sender) \
                     AS sender_label, \
                   m.content, a.file_name AS attachment_file_name \
                 FROM messages AS m \
                 JOIN chats AS c ON c.id = m.room_id \
                 LEFT JOIN direct_conversations AS dc ON dc.room_id = c.id \
                 LEFT JOIN users AS u ON u.id = m.sender_id \
                 LEFT JOIN attachments AS a ON a.id = m.attachment_id \
                 WHERE m.id = $1 AND m.recalled_at IS NULL \
                   AND c.deleted_at IS NULL AND c.locked_at IS NULL",
            )
            .bind(message_id)
            .fetch_optional(pool)
            .await
        })
    }

    pub(crate) async fn message_has_priority_notification(
        &self,
        recipient_id: Uuid,
        message_id: Uuid,
    ) -> Result<bool, sqlx::Error> {
        with_pool!(self, |pool| {
            sqlx::query_scalar(
                "SELECT EXISTS(SELECT 1 FROM notifications \
                 WHERE recipient_id = $1 AND message_id = $2 \
                   AND kind IN ('mention', 'reply'))",
            )
            .bind(recipient_id)
            .bind(message_id)
            .fetch_one(pool)
            .await
        })
    }
}

pub(crate) async fn dispatch_message_batch(
    state: &AppState,
    sender: &dyn PushSender,
    batch_size: i64,
) -> Result<usize, sqlx::Error> {
    let (claim_token, jobs) = state.claim_push_message_jobs(batch_size).await?;
    let count = jobs.len();
    for job in jobs {
        let Some(ctx) = state.message_push_context(job.message_id).await? else {
            state
                .complete_push_message_job(&job.id, &claim_token)
                .await?;
            continue;
        };
        if state
            .message_has_priority_notification(job.recipient_id, job.message_id)
            .await?
        {
            state
                .complete_push_message_job(&job.id, &claim_token)
                .await?;
            continue;
        }
        let decision = match state
            .chat_push_decision(job.recipient_id, ctx.room_id, false)
            .await?
        {
            Some(decision) if decision.deliver => decision,
            _ => {
                state
                    .complete_push_message_job(&job.id, &claim_token)
                    .await?;
                continue;
            }
        };
        if state
            .message_topic_muted(job.recipient_id, job.message_id)
            .await?
        {
            state
                .complete_push_message_job(&job.id, &claim_token)
                .await?;
            continue;
        }
        let level = PushDetailLevel::from_db(&job.detail_level);
        let mut payload = payload_for_message(&ctx, level, decision.preview);
        payload.silent = decision.sound == "none";
        let target = job.as_delivery_target();
        match sender.send(&target, &payload).await {
            PushSendOutcome::Delivered => {
                state
                    .complete_push_message_job(&job.id, &claim_token)
                    .await?
            }
            PushSendOutcome::Expired => {
                state.expire_push_subscription(&job.subscription_id).await?
            }
            PushSendOutcome::Retryable => {
                state
                    .retry_push_message_job(
                        &job,
                        &claim_token,
                        state.web_push_config().max_attempts,
                    )
                    .await?
            }
        }
    }
    Ok(count)
}
