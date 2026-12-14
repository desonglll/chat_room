use axum::{
    extract::State,
    http::{HeaderMap, StatusCode},
    Json,
};
use serde::Serialize;
use utoipa::ToSchema;

use super::{
    delivery::{PushSendOutcome, PushSender},
    models::{
        DeletePushSubscriptionRequest, InspectPushSubscriptionRequest, PushDetailLevel,
        PushPayload, PushSubscriptionStatus, PushSubscriptionView, SavePushSubscriptionRequest,
        TestPushRequest, TestPushResponse, UpdatePushSubscriptionRequest,
    },
    ProductionPushSender,
};
use crate::{state::SharedState, user_handlers::bearer_token};

#[derive(Serialize, ToSchema)]
pub struct WebPushPublicConfig {
    enabled: bool,
    public_key: Option<String>,
    fcm_enabled: bool,
    apns_enabled: bool,
}

fn valid_endpoint(endpoint: &str, allowed_hosts: &[String]) -> bool {
    if endpoint.len() > 2_048 {
        return false;
    }
    reqwest::Url::parse(endpoint).is_ok_and(|url| {
        if url.scheme() != "https" || !url.username().is_empty() || url.password().is_some() {
            return false;
        }
        let Some(host) = url.host_str() else {
            return false;
        };
        allowed_hosts.iter().any(|allowed| {
            host.eq_ignore_ascii_case(allowed)
                || host
                    .to_ascii_lowercase()
                    .ends_with(&format!(".{}", allowed.to_ascii_lowercase()))
        })
    })
}

fn valid_key(value: &str, max_len: usize) -> bool {
    !value.is_empty()
        && value.len() <= max_len
        && value
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_'))
}

async fn user_id(state: &SharedState, headers: &HeaderMap) -> Result<uuid::Uuid, StatusCode> {
    state
        .session_user(bearer_token(headers)?)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
        .map(|user| user.id)
        .ok_or(StatusCode::UNAUTHORIZED)
}

#[utoipa::path(
    get,
    path = "/api/push/config",
    responses(
        (status = 200, description = "Public Web Push configuration", body = WebPushPublicConfig)
    )
)]
pub async fn public_config(State(state): State<SharedState>) -> Json<WebPushPublicConfig> {
    let config = state.web_push_config();
    Json(WebPushPublicConfig {
        enabled: config.enabled,
        public_key: config.enabled.then(|| config.public_key.clone()),
        fcm_enabled: config.fcm.enabled,
        apns_enabled: config.apns.enabled,
    })
}

#[utoipa::path(
    post,
    path = "/api/push/subscriptions",
    request_body = SavePushSubscriptionRequest,
    responses(
        (status = 200, description = "Current browser subscription saved", body = PushSubscriptionView),
        (status = 400, description = "Invalid subscription"),
        (status = 401, description = "Missing or expired session"),
        (status = 409, description = "Endpoint belongs to another subscription")
    )
)]
pub async fn save_subscription(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Json(request): Json<SavePushSubscriptionRequest>,
) -> Result<Json<PushSubscriptionView>, StatusCode> {
    if !state.web_push_config().enabled {
        return Err(StatusCode::NOT_FOUND);
    }
    if !valid_endpoint(
        &request.endpoint,
        &state.web_push_config().allowed_endpoint_hosts,
    ) || !valid_key(&request.keys.p256dh, 256)
        || !valid_key(&request.keys.auth, 128)
    {
        return Err(StatusCode::BAD_REQUEST);
    }
    let user_id = user_id(&state, &headers).await?;
    state
        .save_push_subscription(user_id, &request)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
        .map(Json)
        .ok_or(StatusCode::CONFLICT)
}

#[utoipa::path(
    delete,
    path = "/api/push/subscriptions",
    request_body = DeletePushSubscriptionRequest,
    responses(
        (status = 204, description = "Current browser subscription removed"),
        (status = 400, description = "Invalid endpoint"),
        (status = 401, description = "Missing or expired session")
    )
)]
pub async fn delete_subscription(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Json(request): Json<DeletePushSubscriptionRequest>,
) -> Result<StatusCode, StatusCode> {
    if !valid_endpoint(
        &request.endpoint,
        &state.web_push_config().allowed_endpoint_hosts,
    ) {
        return Err(StatusCode::BAD_REQUEST);
    }
    let user_id = user_id(&state, &headers).await?;
    state
        .delete_push_subscription(user_id, &request.endpoint)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn update_subscription(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Json(request): Json<UpdatePushSubscriptionRequest>,
) -> Result<Json<PushSubscriptionView>, StatusCode> {
    if !state.web_push_config().enabled {
        return Err(StatusCode::NOT_FOUND);
    }
    if !valid_endpoint(
        &request.endpoint,
        &state.web_push_config().allowed_endpoint_hosts,
    ) {
        return Err(StatusCode::BAD_REQUEST);
    }
    let user_id = user_id(&state, &headers).await?;
    state
        .update_push_subscription_detail(user_id, &request.endpoint, request.detail_level)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
        .map(Json)
        .ok_or(StatusCode::NOT_FOUND)
}

pub async fn inspect_subscription(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Json(request): Json<InspectPushSubscriptionRequest>,
) -> Result<Json<PushSubscriptionStatus>, StatusCode> {
    if !valid_endpoint(
        &request.endpoint,
        &state.web_push_config().allowed_endpoint_hosts,
    ) {
        return Err(StatusCode::BAD_REQUEST);
    }
    let user_id = user_id(&state, &headers).await?;
    let detail_level = state
        .inspect_push_subscription(user_id, &request.endpoint)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
    Ok(Json(PushSubscriptionStatus {
        subscribed: detail_level.is_some(),
        detail_level,
    }))
}

pub async fn send_test_push(
    State(state): State<SharedState>,
    headers: HeaderMap,
    body: Option<Json<TestPushRequest>>,
) -> Result<Json<TestPushResponse>, StatusCode> {
    if !state.web_push_config().any_enabled() {
        return Err(StatusCode::NOT_FOUND);
    }
    let user_id = user_id(&state, &headers).await?;
    let endpoint = body.and_then(|Json(req)| req.endpoint);
    if let Some(ep) = endpoint.as_deref() {
        let valid_native = ep.starts_with("fcm:") || ep.starts_with("apns:");
        if !valid_native && !valid_endpoint(ep, &state.web_push_config().allowed_endpoint_hosts) {
            return Err(StatusCode::BAD_REQUEST);
        }
    }
    let targets = state
        .user_push_targets(user_id, endpoint.as_deref())
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
    if targets.is_empty() {
        return Ok(Json(TestPushResponse {
            sent: 0,
            failed: 0,
            expired: 0,
        }));
    }
    let sender = ProductionPushSender::new(state.web_push_config())
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
    let mut sent = 0;
    let mut failed = 0;
    let mut expired = 0;
    for target in targets {
        let level = PushDetailLevel::from_db(&target.detail_level);
        let payload = PushPayload {
            title: "Echo Gate".into(),
            body: match level {
                PushDetailLevel::Full => Some("Test push notification is working.".into()),
                PushDetailLevel::SenderOnly => None,
                PushDetailLevel::Minimal => None,
            },
            url: "/".into(),
            tag: "test:push".into(),
            silent: false,
        };
        match sender.send(&target, &payload).await {
            PushSendOutcome::Delivered => sent += 1,
            PushSendOutcome::Expired => {
                let _ = state
                    .expire_push_subscription(&target.subscription_id)
                    .await;
                expired += 1;
            }
            PushSendOutcome::Retryable => failed += 1,
        }
    }
    Ok(Json(TestPushResponse {
        sent,
        failed,
        expired,
    }))
}
