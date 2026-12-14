//! Database persistence for `ai_gateway_settings` with atomic hot reload.

use chrono::Utc;
use uuid::Uuid;

use super::gateway::{AiGatewayRow, AiGatewaySettingsView, RuntimeAiGateway, UpdateAiGatewayRequest};
use crate::state::{with_pool, AppState};

pub(crate) async fn load_gateway_row(
    pool: &crate::storage::DatabasePool,
) -> Result<Option<AiGatewayRow>, sqlx::Error> {
    let sql = "SELECT enabled, provider, base_url, api_key, chat_model, fast_model, vision_model, \
         embedding_model, embedding_base_url, embedding_api_key, proactive_enabled, \
         CAST(proactive_cooldown_secs AS BIGINT) AS proactive_cooldown_secs, \
         CAST(proactive_min_messages AS BIGINT) AS proactive_min_messages, \
         composer_assist_enabled, \
         CAST(max_context_messages AS BIGINT) AS max_context_messages, \
         CAST(request_timeout_secs AS BIGINT) AS request_timeout_secs, \
         system_prompt_extra, updated_by, updated_at \
         FROM ai_gateway_settings WHERE id = 1";
    match pool {
        crate::storage::DatabasePool::Sqlite(p) => sqlx::query_as(sql).fetch_optional(p).await,
        crate::storage::DatabasePool::Postgres(p) => sqlx::query_as(sql).fetch_optional(p).await,
    }
}

impl AppState {
    pub(crate) async fn save_ai_gateway_settings(
        &self,
        actor_id: Uuid,
        req: UpdateAiGatewayRequest,
    ) -> Result<AiGatewaySettingsView, String> {
        let provider = req.provider.trim().to_ascii_lowercase();
        if !matches!(
            provider.as_str(),
            "openai" | "anthropic" | "gemini" | "openai_compatible"
        ) {
            return Err("provider must be openai, anthropic, gemini, or openai_compatible".into());
        }
        let base_url = validate_optional_url(&req.base_url, "base_url")?;
        let embedding_base_url =
            validate_optional_url(&req.embedding_base_url, "embedding_base_url")?;

        let current = self.ai_gateway_snapshot().settings;
        let next_api_key = merge_secret(req.clear_api_key, req.api_key.as_deref(), &current.api_key);
        let next_embedding_key = merge_secret(
            req.clear_embedding_api_key,
            req.embedding_api_key.as_deref(),
            &current.embedding_api_key,
        );

        let now = Utc::now();
        let next_row = AiGatewayRow {
            enabled: req.enabled,
            provider,
            base_url,
            api_key: next_api_key,
            chat_model: req.chat_model.trim().to_owned(),
            fast_model: req.fast_model.trim().to_owned(),
            vision_model: req.vision_model.trim().to_owned(),
            embedding_model: req.embedding_model.trim().to_owned(),
            embedding_base_url,
            embedding_api_key: next_embedding_key,
            proactive_enabled: req.proactive_enabled,
            proactive_cooldown_secs: req.proactive_cooldown_secs.clamp(15, 86_400),
            proactive_min_messages: req.proactive_min_messages.clamp(2, 200),
            composer_assist_enabled: req.composer_assist_enabled,
            max_context_messages: req.max_context_messages.clamp(10, 200),
            request_timeout_secs: req.request_timeout_secs.clamp(5, 300),
            system_prompt_extra: req.system_prompt_extra.trim().chars().take(2000).collect(),
            updated_by: Some(actor_id),
            updated_at: now,
        };

        with_pool!(self, |pool| {
            sqlx::query(
                "UPDATE ai_gateway_settings SET \
                 enabled = $1, provider = $2, base_url = $3, api_key = $4, \
                 chat_model = $5, fast_model = $6, vision_model = $7, \
                 embedding_model = $8, embedding_base_url = $9, embedding_api_key = $10, \
                 proactive_enabled = $11, proactive_cooldown_secs = $12, \
                 proactive_min_messages = $13, composer_assist_enabled = $14, \
                 max_context_messages = $15, request_timeout_secs = $16, \
                 system_prompt_extra = $17, updated_by = $18, updated_at = $19 \
                 WHERE id = 1",
            )
            .bind(next_row.enabled)
            .bind(&next_row.provider)
            .bind(&next_row.base_url)
            .bind(&next_row.api_key)
            .bind(&next_row.chat_model)
            .bind(&next_row.fast_model)
            .bind(&next_row.vision_model)
            .bind(&next_row.embedding_model)
            .bind(&next_row.embedding_base_url)
            .bind(&next_row.embedding_api_key)
            .bind(next_row.proactive_enabled)
            .bind(next_row.proactive_cooldown_secs)
            .bind(next_row.proactive_min_messages)
            .bind(next_row.composer_assist_enabled)
            .bind(next_row.max_context_messages)
            .bind(next_row.request_timeout_secs)
            .bind(&next_row.system_prompt_extra)
            .bind(actor_id)
            .bind(now)
            .execute(pool)
            .await
            .map(|_| ())
        })
        .map_err(|err| format!("save ai gateway settings failed: {err}"))?;

        let runtime = RuntimeAiGateway::from_sources(&self.config.ai, Some(next_row));
        let view = runtime.view();
        *self.ai_gateway.write().unwrap() = runtime;
        Ok(view)
    }
}

fn validate_optional_url(raw: &str, field: &str) -> Result<String, String> {
    let trimmed = raw.trim().trim_end_matches('/').to_owned();
    if !trimmed.is_empty() && !trimmed.starts_with("http://") && !trimmed.starts_with("https://") {
        return Err(format!("{field} must start with http:// or https://"));
    }
    Ok(trimmed)
}

fn merge_secret(clear: bool, incoming: Option<&str>, existing: &str) -> String {
    if clear {
        return String::new();
    }
    match incoming.map(str::trim).filter(|v| !v.is_empty()) {
        Some(value) => value.to_owned(),
        None => existing.to_owned(),
    }
}
