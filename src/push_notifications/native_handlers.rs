//! Native mobile device push token endpoints (`/api/push/native/*`) for Android FCM & iOS APNs.

use axum::{
    extract::State,
    http::{HeaderMap, StatusCode},
    Json,
};

use super::models::{
    NativePushTokenRequest, PushDetailLevel, PushSubscriptionStatus, PushSubscriptionView,
    PushTransport, SaveNativePushSubscriptionRequest, UpdateNativePushSubscriptionRequest,
};
use crate::{state::SharedState, user_handlers::bearer_token};

fn valid_native_token(transport: PushTransport, token: &str) -> bool {
    let trimmed = token.trim();
    if trimmed.len() < 16 || trimmed.len() > 4_096 {
        return false;
    }
    match transport {
        PushTransport::Apns => {
            trimmed.len() >= 32
                && trimmed.len() <= 512
                && trimmed.bytes().all(|b| b.is_ascii_hexdigit())
        }
        PushTransport::Fcm => trimmed
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b':' | b'.')),
        PushTransport::WebPush => false,
    }
}

fn transport_enabled(state: &SharedState, transport: PushTransport) -> bool {
    let cfg = state.web_push_config();
    match transport {
        PushTransport::Fcm => cfg.fcm.enabled,
        PushTransport::Apns => cfg.apns.enabled,
        PushTransport::WebPush => false,
    }
}

async fn user_id(state: &SharedState, headers: &HeaderMap) -> Result<uuid::Uuid, StatusCode> {
    state
        .session_user(bearer_token(headers)?)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
        .map(|user| user.id)
        .ok_or(StatusCode::UNAUTHORIZED)
}

pub async fn save_native_subscription(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Json(request): Json<SaveNativePushSubscriptionRequest>,
) -> Result<Json<PushSubscriptionView>, StatusCode> {
    if !transport_enabled(&state, request.transport) {
        return Err(StatusCode::NOT_FOUND);
    }
    if !valid_native_token(request.transport, &request.token) {
        return Err(StatusCode::BAD_REQUEST);
    }
    let user_id = user_id(&state, &headers).await?;
    let platform = request
        .platform
        .as_deref()
        .map(str::trim)
        .filter(|value| matches!(*value, "ios" | "android"))
        .unwrap_or(match request.transport {
            PushTransport::Apns => "ios",
            PushTransport::Fcm => "android",
            PushTransport::WebPush => "web",
        });
    let level = request.detail_level.unwrap_or(PushDetailLevel::Full);
    state
        .save_native_push_subscription(
            user_id,
            request.transport,
            request.token.trim(),
            platform,
            level,
        )
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
        .map(Json)
        .ok_or(StatusCode::CONFLICT)
}

pub async fn update_native_subscription(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Json(request): Json<UpdateNativePushSubscriptionRequest>,
) -> Result<Json<PushSubscriptionView>, StatusCode> {
    if !transport_enabled(&state, request.transport) {
        return Err(StatusCode::NOT_FOUND);
    }
    if !valid_native_token(request.transport, &request.token) {
        return Err(StatusCode::BAD_REQUEST);
    }
    let user_id = user_id(&state, &headers).await?;
    let endpoint = request.transport.canonical_endpoint(request.token.trim());
    state
        .update_push_subscription_detail(user_id, &endpoint, request.detail_level)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
        .map(Json)
        .ok_or(StatusCode::NOT_FOUND)
}

pub async fn delete_native_subscription(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Json(request): Json<NativePushTokenRequest>,
) -> Result<StatusCode, StatusCode> {
    if !valid_native_token(request.transport, &request.token) {
        return Err(StatusCode::BAD_REQUEST);
    }
    let user_id = user_id(&state, &headers).await?;
    let endpoint = request.transport.canonical_endpoint(request.token.trim());
    state
        .delete_push_subscription(user_id, &endpoint)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn inspect_native_subscription(
    State(state): State<SharedState>,
    headers: HeaderMap,
    Json(request): Json<NativePushTokenRequest>,
) -> Result<Json<PushSubscriptionStatus>, StatusCode> {
    if !valid_native_token(request.transport, &request.token) {
        return Err(StatusCode::BAD_REQUEST);
    }
    let user_id = user_id(&state, &headers).await?;
    let endpoint = request.transport.canonical_endpoint(request.token.trim());
    let detail_level = state
        .inspect_push_subscription(user_id, &endpoint)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;
    Ok(Json(PushSubscriptionStatus {
        subscribed: detail_level.is_some(),
        detail_level,
    }))
}
