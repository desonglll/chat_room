//! Runtime configuration and infrastructure accessors for application state.

use std::time::Duration;

use sqlx::{PgPool, SqlitePool};

use crate::{
    admin_metrics::RuntimeMetrics,
    ai::{AiAssistant, AiRuntimeStatus, RuntimeAiGateway},
    attachment_content::ContentHashLocks,
    attachment_storage::AttachmentStore,
    attachments::upload_hashes::UploadHashTracker,
    knowledge::MessageIndex,
    state::AppState,
    storage,
};

impl AppState {
    pub fn pool(&self) -> &SqlitePool {
        match &self.pool {
            storage::DatabasePool::Sqlite(pool) => pool,
            storage::DatabasePool::Postgres(_) => {
                panic!("SQLite pool requested for PostgreSQL state")
            }
        }
    }

    pub fn postgres_pool(&self) -> Option<&PgPool> {
        match &self.pool {
            storage::DatabasePool::Postgres(pool) => Some(pool),
            storage::DatabasePool::Sqlite(_) => None,
        }
    }

    pub(crate) fn database_pool(&self) -> &storage::DatabasePool {
        &self.pool
    }

    pub fn max_upload_bytes(&self) -> usize {
        self.max_upload_bytes
    }

    pub fn ai_enabled(&self) -> bool {
        self.ai_gateway
            .read()
            .map(|g| g.assistant.is_some())
            .unwrap_or(false)
    }

    pub fn ai_status(&self) -> AiRuntimeStatus {
        self.ai_gateway
            .read()
            .map(|g| g.status())
            .unwrap_or(AiRuntimeStatus::Disabled)
    }

    pub(crate) fn ai_gateway_snapshot(&self) -> RuntimeAiGateway {
        self.ai_gateway.read().unwrap().clone()
    }

    pub(crate) fn ai_assistant(&self) -> Option<AiAssistant> {
        self.ai_gateway
            .read()
            .ok()
            .and_then(|g| g.assistant.clone())
    }

    pub(crate) fn message_index(&self) -> Option<&MessageIndex> {
        self.message_index.as_ref()
    }

    pub(crate) fn ai_max_context_messages(&self) -> usize {
        self.ai_gateway
            .read()
            .map(|g| g.effective_config.max_context_messages)
            .unwrap_or(self.config.ai.max_context_messages)
    }

    pub(crate) fn ai_analysis_context_messages(&self) -> usize {
        self.config.ai.analysis_context_messages.min(5_000)
    }

    pub(crate) fn ai_suggest_cooldown(&self) -> Duration {
        Duration::from_secs(self.config.ai.suggest_cooldown_secs)
    }

    pub(crate) fn ai_answer_cache_ttl_secs(&self) -> u64 {
        self.config.ai.stream_total_timeout_secs.saturating_add(300)
    }

    pub(crate) fn realtime_config(&self) -> &crate::config::RealtimeConfig {
        &self.config.realtime
    }

    pub(crate) fn poke_cooldown(&self) -> Duration {
        Duration::from_secs(self.config.realtime.poke_cooldown_secs)
    }

    pub(crate) fn session_lifetime_days(&self) -> i64 {
        self.config.auth.session_lifetime_days
    }

    pub(crate) fn auth_rate_limits(&self) -> &crate::security::AuthRateLimits {
        &self.auth_rate_limits
    }

    pub(crate) fn trust_proxy_headers(&self) -> bool {
        self.config.security.trust_proxy_headers
    }

    pub(crate) fn redis_cache(&self) -> Option<&crate::cache::RedisCache> {
        self.redis_cache.as_ref()
    }

    pub(crate) async fn invalidate_message_cache(&self, room_id: uuid::Uuid) {
        if let Some(cache) = self.redis_cache() {
            // TG-203: a channel post write also changes its discussion group (database triggers
            // copy, recall and edit the post there), so that group's history goes stale too.
            let linked = self
                .chat(room_id)
                .await
                .filter(|chat| chat.chat_type == crate::chats::ChatType::Channel)
                .and_then(|chat| chat.linked_chat_id);
            for room_id in std::iter::once(room_id).chain(linked) {
                if let Err(error) = cache.invalidate_message_history(room_id).await {
                    tracing::warn!(%room_id, "invalidate Redis message cache failed: {error:#}");
                }
            }
        }
    }

    pub(crate) fn work_queue(&self) -> &crate::work_queue::WorkQueue {
        &self.work_queue
    }

    pub fn chunk_body_limit_bytes(&self) -> usize {
        self.config.chunk_size_bytes().unwrap_or(8 * 1024 * 1024)
    }

    pub fn attachment_store(&self) -> &AttachmentStore {
        &self.attachment_store
    }

    pub(crate) fn content_hash_locks(&self) -> &ContentHashLocks {
        &self.content_hash_locks
    }

    pub(crate) fn upload_hashes(&self) -> &UploadHashTracker {
        &self.upload_hashes
    }

    pub(crate) fn runtime_metrics(&self) -> &RuntimeMetrics {
        &self.runtime_metrics
    }

    pub(crate) fn database_backend(&self) -> &'static str {
        match &self.pool {
            storage::DatabasePool::Sqlite(_) => "sqlite",
            storage::DatabasePool::Postgres(_) => "postgres",
        }
    }

    pub(crate) fn registration_mode(&self) -> &str {
        &self.config.auth.registration_mode
    }

    pub(crate) fn web_push_config(&self) -> &crate::push_notifications::WebPushConfig {
        &self.config.web_push
    }

    pub(crate) fn orphan_retention_hours(&self) -> i64 {
        self.config.admin.orphan_retention_hours
    }

    pub(crate) fn deleted_room_retention_days(&self) -> i64 {
        self.config.admin.deleted_room_retention_days
    }
}
