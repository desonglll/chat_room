use std::time::Duration;

use axum::{
    extract::{Request, State},
    http::{
        header::{
            ACCEPT_RANGES, AUTHORIZATION, CONTENT_DISPOSITION, CONTENT_LENGTH, CONTENT_RANGE,
            CONTENT_TYPE, ETAG, IF_NONE_MATCH, RANGE,
        },
        HeaderName, HeaderValue, Method,
    },
    middleware::Next,
    response::Response,
};
use tower_http::cors::{AllowOrigin, CorsLayer};

use crate::config::SecurityConfig;

pub(crate) fn cors_layer(config: &SecurityConfig) -> CorsLayer {
    let x_room_password = HeaderName::from_static("x-room-password");
    let x_request_id = HeaderName::from_static("x-request-id");
    let layer = CorsLayer::new()
        .allow_methods([
            Method::GET,
            Method::POST,
            Method::PUT,
            Method::PATCH,
            Method::DELETE,
            Method::OPTIONS,
        ])
        .allow_headers([
            AUTHORIZATION,
            CONTENT_TYPE,
            RANGE,
            IF_NONE_MATCH,
            x_room_password,
            x_request_id.clone(),
        ])
        .expose_headers([
            ETAG,
            CONTENT_RANGE,
            ACCEPT_RANGES,
            CONTENT_DISPOSITION,
            CONTENT_LENGTH,
            x_request_id,
        ])
        .max_age(Duration::from_secs(3600));
    if config.cors_allowed_origins.is_empty() {
        layer
    } else {
        let origins = config
            .cors_allowed_origins
            .iter()
            .map(|origin| origin.parse().expect("validated CORS origin"))
            .collect::<Vec<HeaderValue>>();
        layer.allow_origin(AllowOrigin::list(origins))
    }
}

/// `csp` is built once at startup (`csp::content_security_policy`, TG-1209).
pub(crate) async fn security_headers(
    State(csp): State<HeaderValue>,
    request: Request,
    next: Next,
) -> Response {
    let mut response = next.run(request).await;
    let headers = response.headers_mut();
    headers.insert("content-security-policy", csp);
    headers.insert("x-frame-options", HeaderValue::from_static("DENY"));
    headers.insert(
        "x-content-type-options",
        HeaderValue::from_static("nosniff"),
    );
    headers.insert(
        "referrer-policy",
        HeaderValue::from_static("strict-origin-when-cross-origin"),
    );
    // TG-401/TG-402: voice and round video messages record from this origin's own pages only.
    // TG-407 location sharing reads the browser position; `geolocation=()` (TG-401's original
    // value) made every share fail with PERMISSION_DENIED in production (found by TG-1206).
    headers.insert(
        "permissions-policy",
        HeaderValue::from_static("camera=(self), microphone=(self), geolocation=(self)"),
    );
    response
}
