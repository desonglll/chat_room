//! Admin HTTP handlers for runtime AI gateway configuration, connectivity testing, and model discovery.

use std::time::{Duration, Instant};

use axum::{
    extract::State,
    http::{HeaderMap, StatusCode},
    Json,
};
use serde::{Deserialize, Serialize};
use utoipa::ToSchema;

use crate::{
    admin::access::require_admin,
    ai::{
        gateway::{non_empty, AiGatewaySettingsView, UpdateAiGatewayRequest},
        AiAssistant, AiConfig,
    },
    state::SharedState,
};

#[derive(Debug, Deserialize, ToSchema)]
pub struct TestAiGatewayRequest {
    pub provider: Option<String>,
    pub base_url: Option<String>,
    pub api_key: Option<String>,
    pub chat_model: Option<String>,
}

#[derive(Debug, Serialize, ToSchema)]
pub struct TestAiGatewayResponse {
    pub ok: bool,
    pub latency_ms: u64,
    pub provider: String,
    pub model: String,
    pub reply_preview: Option<String>,
    pub error: Option<String>,
}

#[derive(Debug, Deserialize, ToSchema)]
pub struct FetchGatewayModelsRequest {
    pub provider: Option<String>,
    pub base_url: Option<String>,
    pub api_key: Option<String>,
}

#[derive(Debug, Serialize, ToSchema)]
pub struct FetchGatewayModelsResponse {
    pub models: Vec<String>,
    pub source_url: String,
}

pub async fn get_gateway(
    State(state): State<SharedState>,
    headers: HeaderMap,
) -> Result<Json<AiGatewaySettingsView>, StatusCode> {
    let _admin = require_admin(&state, &headers).await?;
    Ok(Json(state.ai_gateway_snapshot().view()))
}

pub async fn update_gateway(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Json(req): Json<UpdateAiGatewayRequest>,
) -> Result<Json<AiGatewaySettingsView>, (StatusCode, String)> {
    let admin = require_admin(&state, &headers)
        .await
        .map_err(|status| (status, "admin access required".into()))?;
    let view = state
        .save_ai_gateway_settings(admin.id, req)
        .await
        .map_err(|msg| (StatusCode::BAD_REQUEST, msg))?;
    Ok(Json(view))
}

pub async fn test_gateway(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Json(req): Json<TestAiGatewayRequest>,
) -> Result<Json<TestAiGatewayResponse>, StatusCode> {
    let _admin = require_admin(&state, &headers).await?;
    let snap = state.ai_gateway_snapshot();

    let provider = req
        .provider
        .as_deref()
        .and_then(non_empty)
        .unwrap_or_else(|| snap.settings.provider.clone());
    let base_url = req
        .base_url
        .as_deref()
        .and_then(non_empty)
        .or_else(|| non_empty(&snap.settings.base_url));
    let model = req
        .chat_model
        .as_deref()
        .and_then(non_empty)
        .unwrap_or_else(|| snap.settings.chat_model.clone());
    let api_key = req
        .api_key
        .as_deref()
        .and_then(non_empty)
        .or(snap.effective_api_key.clone());

    if model.trim().is_empty() {
        return Ok(Json(TestAiGatewayResponse {
            ok: false,
            latency_ms: 0,
            provider,
            model,
            reply_preview: None,
            error: Some("请先填写主分析模型名称 (chat_model)".into()),
        }));
    }
    let Some(api_key) = api_key else {
        return Ok(Json(TestAiGatewayResponse {
            ok: false,
            latency_ms: 0,
            provider,
            model,
            reply_preview: None,
            error: Some("请先填写 API Key".into()),
        }));
    };

    let mut cfg = AiConfig::default();
    cfg.enabled = true;
    cfg.provider = provider.clone();
    cfg.base_url = base_url;
    cfg.model = model.clone();
    cfg.request_timeout_secs = 20;

    let assistant = AiAssistant::new(&cfg, api_key);
    let started = Instant::now();
    match assistant
        .complete_text(
            "You are a connectivity health probe. Reply with exactly: OK",
            "ping",
            false,
        )
        .await
    {
        Ok((reply, _usage)) => Ok(Json(TestAiGatewayResponse {
            ok: true,
            latency_ms: started.elapsed().as_millis() as u64,
            provider,
            model,
            reply_preview: Some(reply.chars().take(120).collect()),
            error: None,
        })),
        Err(err) => {
            let safe_msg = format!("{err}")
                .lines()
                .next()
                .unwrap_or("request failed")
                .chars()
                .take(240)
                .collect();
            Ok(Json(TestAiGatewayResponse {
                ok: false,
                latency_ms: started.elapsed().as_millis() as u64,
                provider,
                model,
                reply_preview: None,
                error: Some(safe_msg),
            }))
        }
    }
}

pub async fn fetch_gateway_models(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Json(req): Json<FetchGatewayModelsRequest>,
) -> Result<Json<FetchGatewayModelsResponse>, (StatusCode, String)> {
    let _admin = require_admin(&state, &headers)
        .await
        .map_err(|s| (s, "admin access required".into()))?;
    let snap = state.ai_gateway_snapshot();
    let provider = req
        .provider
        .as_deref()
        .and_then(non_empty)
        .unwrap_or_else(|| snap.settings.provider.clone());
    let base_url = req
        .base_url
        .as_deref()
        .and_then(non_empty)
        .or_else(|| non_empty(&snap.settings.base_url))
        .unwrap_or_else(|| match provider.as_str() {
            "anthropic" => "https://api.anthropic.com/v1".into(),
            "gemini" => "https://generativelanguage.googleapis.com/v1beta/openai".into(),
            _ => "https://api.openai.com/v1".into(),
        });
    let api_key = req
        .api_key
        .as_deref()
        .and_then(non_empty)
        .or(snap.effective_api_key.clone())
        .ok_or_else(|| (StatusCode::BAD_REQUEST, "请先填写 API Key".into()))?;

    let url = format!("{}/models", base_url.trim_end_matches('/'));
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(15))
        .build()
        .map_err(|err| (StatusCode::INTERNAL_SERVER_ERROR, err.to_string()))?;

    let mut request = client.get(&url);
    if provider == "anthropic" && base_url.contains("anthropic.com") {
        request = request
            .header("x-api-key", &api_key)
            .header("anthropic-version", "2023-06-01");
    } else {
        request = request.bearer_auth(&api_key);
    }

    let resp = request
        .send()
        .await
        .map_err(|err| (StatusCode::BAD_GATEWAY, format!("连接网关失败: {err}")))?;
    if !resp.status().is_success() {
        let code = resp.status();
        return Err((
            StatusCode::BAD_GATEWAY,
            format!("网关返回 HTTP {code}"),
        ));
    }
    let body: serde_json::Value = resp
        .json()
        .await
        .map_err(|err| (StatusCode::BAD_GATEWAY, format!("解析模型列表失败: {err}")))?;

    let mut models: Vec<String> = body
        .get("data")
        .and_then(|v| v.as_array())
        .into_iter()
        .flatten()
        .filter_map(|item| item.get("id").and_then(|id| id.as_str()).map(str::to_owned))
        .collect();
    models.sort();
    models.dedup();
    Ok(Json(FetchGatewayModelsResponse {
        models,
        source_url: url,
    }))
}
