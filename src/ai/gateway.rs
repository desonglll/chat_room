//! Hot-reloadable runtime AI gateway configuration models and secret masking.

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use utoipa::ToSchema;
use uuid::Uuid;

use super::{AiAssistant, AiConfig, AiRuntimeStatus};

#[derive(Clone, Debug, sqlx::FromRow)]
pub struct AiGatewayRow {
    pub enabled: bool,
    pub provider: String,
    pub base_url: String,
    pub api_key: String,
    pub chat_model: String,
    pub fast_model: String,
    pub vision_model: String,
    pub embedding_model: String,
    pub embedding_base_url: String,
    pub embedding_api_key: String,
    pub proactive_enabled: bool,
    pub proactive_cooldown_secs: i64,
    pub proactive_min_messages: i64,
    pub composer_assist_enabled: bool,
    pub max_context_messages: i64,
    pub request_timeout_secs: i64,
    pub system_prompt_extra: String,
    pub updated_by: Option<Uuid>,
    pub updated_at: DateTime<Utc>,
}

impl Default for AiGatewayRow {
    fn default() -> Self {
        Self {
            enabled: false,
            provider: "openai_compatible".into(),
            base_url: String::new(),
            api_key: String::new(),
            chat_model: String::new(),
            fast_model: String::new(),
            vision_model: String::new(),
            embedding_model: String::new(),
            embedding_base_url: String::new(),
            embedding_api_key: String::new(),
            proactive_enabled: true,
            proactive_cooldown_secs: 180,
            proactive_min_messages: 6,
            composer_assist_enabled: true,
            max_context_messages: 40,
            request_timeout_secs: 60,
            system_prompt_extra: String::new(),
            updated_by: None,
            updated_at: Utc::now(),
        }
    }
}

#[derive(Clone, Debug, Serialize, ToSchema)]
pub struct AiGatewaySettingsView {
    pub enabled: bool,
    pub status: AiRuntimeStatus,
    pub provider: String,
    pub base_url: String,
    pub has_api_key: bool,
    pub api_key_masked: String,
    pub chat_model: String,
    pub fast_model: String,
    pub vision_model: String,
    pub embedding_model: String,
    pub embedding_base_url: String,
    pub has_embedding_api_key: bool,
    pub embedding_api_key_masked: String,
    pub proactive_enabled: bool,
    pub proactive_cooldown_secs: i64,
    pub proactive_min_messages: i64,
    pub composer_assist_enabled: bool,
    pub max_context_messages: i64,
    pub request_timeout_secs: i64,
    pub system_prompt_extra: String,
    pub updated_at: DateTime<Utc>,
}

#[derive(Debug, Deserialize, ToSchema)]
pub struct UpdateAiGatewayRequest {
    pub enabled: bool,
    pub provider: String,
    #[serde(default)]
    pub base_url: String,
    #[serde(default)]
    pub api_key: Option<String>,
    #[serde(default)]
    pub clear_api_key: bool,
    #[serde(default)]
    pub chat_model: String,
    #[serde(default)]
    pub fast_model: String,
    #[serde(default)]
    pub vision_model: String,
    #[serde(default)]
    pub embedding_model: String,
    #[serde(default)]
    pub embedding_base_url: String,
    #[serde(default)]
    pub embedding_api_key: Option<String>,
    #[serde(default)]
    pub clear_embedding_api_key: bool,
    #[serde(default = "default_true")]
    pub proactive_enabled: bool,
    #[serde(default = "default_cooldown")]
    pub proactive_cooldown_secs: i64,
    #[serde(default = "default_min_messages")]
    pub proactive_min_messages: i64,
    #[serde(default = "default_true")]
    pub composer_assist_enabled: bool,
    #[serde(default = "default_max_context")]
    pub max_context_messages: i64,
    #[serde(default = "default_timeout")]
    pub request_timeout_secs: i64,
    #[serde(default)]
    pub system_prompt_extra: String,
}

fn default_true() -> bool {
    true
}
fn default_cooldown() -> i64 {
    180
}
fn default_min_messages() -> i64 {
    6
}
fn default_max_context() -> i64 {
    40
}
fn default_timeout() -> i64 {
    60
}

#[derive(Clone)]
pub struct RuntimeAiGateway {
    pub settings: AiGatewayRow,
    pub effective_config: AiConfig,
    pub effective_api_key: Option<String>,
    pub assistant: Option<AiAssistant>,
}

impl RuntimeAiGateway {
    pub fn from_sources(static_cfg: &AiConfig, db_row: Option<AiGatewayRow>) -> Self {
        let row = db_row.unwrap_or_default();
        let db_configured = row.enabled
            || !row.base_url.trim().is_empty()
            || !row.chat_model.trim().is_empty()
            || !row.api_key.trim().is_empty();

        if !db_configured && static_cfg.enabled {
            let api_key = static_cfg.resolved_api_key();
            let assistant = api_key
                .as_ref()
                .map(|key| AiAssistant::new(static_cfg, key.clone()));
            let mut merged = row;
            merged.enabled = static_cfg.enabled;
            merged.provider = static_cfg.provider.clone();
            merged.base_url = static_cfg.base_url.clone().unwrap_or_default();
            merged.chat_model = static_cfg.model.clone();
            merged.fast_model = static_cfg.fast_model.clone().unwrap_or_default();
            merged.vision_model = static_cfg.vision_model.clone().unwrap_or_default();
            merged.max_context_messages = static_cfg.max_context_messages as i64;
            merged.request_timeout_secs = static_cfg.request_timeout_secs as i64;
            return Self {
                settings: merged,
                effective_config: static_cfg.clone(),
                effective_api_key: api_key,
                assistant,
            };
        }

        let mut cfg = static_cfg.clone();
        cfg.enabled = row.enabled;
        cfg.provider = row.provider.clone();
        cfg.base_url = non_empty(&row.base_url);
        cfg.model = row.chat_model.trim().to_owned();
        cfg.fast_model = non_empty(&row.fast_model);
        cfg.vision_model = non_empty(&row.vision_model);
        cfg.max_context_messages = row.max_context_messages.clamp(10, 200) as usize;
        cfg.request_timeout_secs = row.request_timeout_secs.clamp(5, 300) as u64;

        let resolved_key = non_empty(&row.api_key).or_else(|| {
            if !static_cfg.api_key_env.trim().is_empty() {
                std::env::var(static_cfg.api_key_env.trim())
                    .ok()
                    .and_then(|v| non_empty(&v))
            } else {
                None
            }
        });

        let assistant = if row.enabled && !cfg.model.is_empty() {
            resolved_key
                .as_ref()
                .map(|key| AiAssistant::new(&cfg, key.clone()))
        } else {
            None
        };

        Self {
            settings: row,
            effective_config: cfg,
            effective_api_key: resolved_key,
            assistant,
        }
    }

    pub fn status(&self) -> AiRuntimeStatus {
        if self.assistant.is_some() {
            AiRuntimeStatus::Ready
        } else if self.settings.enabled {
            AiRuntimeStatus::MissingCredentials
        } else {
            AiRuntimeStatus::Disabled
        }
    }

    pub fn view(&self) -> AiGatewaySettingsView {
        let s = &self.settings;
        let has_key = self.effective_api_key.is_some();
        let masked_key = if !s.api_key.trim().is_empty() {
            mask_secret(&s.api_key)
        } else if has_key {
            "env:****".into()
        } else {
            String::new()
        };
        AiGatewaySettingsView {
            enabled: s.enabled,
            status: self.status(),
            provider: s.provider.clone(),
            base_url: s.base_url.clone(),
            has_api_key: has_key,
            api_key_masked: masked_key,
            chat_model: s.chat_model.clone(),
            fast_model: s.fast_model.clone(),
            vision_model: s.vision_model.clone(),
            embedding_model: s.embedding_model.clone(),
            embedding_base_url: s.embedding_base_url.clone(),
            has_embedding_api_key: !s.embedding_api_key.trim().is_empty(),
            embedding_api_key_masked: mask_secret(&s.embedding_api_key),
            proactive_enabled: s.proactive_enabled,
            proactive_cooldown_secs: s.proactive_cooldown_secs,
            proactive_min_messages: s.proactive_min_messages,
            composer_assist_enabled: s.composer_assist_enabled,
            max_context_messages: s.max_context_messages,
            request_timeout_secs: s.request_timeout_secs,
            system_prompt_extra: s.system_prompt_extra.clone(),
            updated_at: s.updated_at,
        }
    }
}

pub(crate) fn non_empty(value: &str) -> Option<String> {
    let trimmed = value.trim();
    (!trimmed.is_empty()).then(|| trimmed.to_owned())
}

pub(crate) fn mask_secret(secret: &str) -> String {
    let trimmed = secret.trim();
    if trimmed.is_empty() {
        return String::new();
    }
    let chars: Vec<char> = trimmed.chars().collect();
    if chars.len() <= 8 {
        return "****".into();
    }
    let head: String = chars[..3].iter().collect();
    let tail: String = chars[chars.len() - 4..].iter().collect();
    format!("{head}****{tail}")
}
