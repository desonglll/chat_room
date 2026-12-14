use axum::{
    extract::State,
    http::{header, HeaderValue, StatusCode},
    response::{IntoResponse, Response},
};
use serde_json::json;

use crate::state::SharedState;

const JSON_CACHE: &str = "public, max-age=3600";

fn json_document(body: serde_json::Value) -> Response {
    let payload = serde_json::to_vec(&body).unwrap_or_else(|_| b"{}".to_vec());
    let mut response = (StatusCode::OK, payload).into_response();
    let headers = response.headers_mut();
    headers.insert(
        header::CONTENT_TYPE,
        HeaderValue::from_static("application/json; charset=utf-8"),
    );
    headers.insert(header::CACHE_CONTROL, HeaderValue::from_static(JSON_CACHE));
    response
}

/// Serves `/.well-known/apple-app-site-association` for iOS Universal Links.
/// Returns 404 (not SPA HTML) when no Apple App IDs are configured.
pub(crate) async fn apple_app_site_association(State(state): State<SharedState>) -> Response {
    let app_ids = &state.config.app_links.apple_app_ids;
    if app_ids.is_empty() {
        return StatusCode::NOT_FOUND.into_response();
    }
    let body = json!({
        "applinks": {
            "details": [
                {
                    "appIDs": app_ids,
                    "components": [
                        { "/": "/chat/*" },
                        { "/": "/joinchat/*" },
                        { "/": "/addstickers/*" },
                        { "/": "/public/*" },
                        { "/": "/add/*" },
                        { "/": "/saved" }
                    ]
                }
            ]
        }
    });
    json_document(body)
}

/// Serves `/.well-known/assetlinks.json` for Android App Links.
/// Returns 404 (not SPA HTML) when Android package / fingerprints are unconfigured.
pub(crate) async fn android_asset_links(State(state): State<SharedState>) -> Response {
    let cfg = &state.config.app_links;
    if cfg.android_package_name.trim().is_empty() || cfg.android_sha256_cert_fingerprints.is_empty()
    {
        return StatusCode::NOT_FOUND.into_response();
    }
    let body = json!([
        {
            "relation": ["delegate_permission/common.handle_all_urls"],
            "target": {
                "namespace": "android_app",
                "package_name": cfg.android_package_name.trim(),
                "sha256_cert_fingerprints": cfg.android_sha256_cert_fingerprints,
            }
        }
    ]);
    json_document(body)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        build_app_with_web,
        config::{AppConfig, AppLinksConfig},
        state::AppState,
    };
    use std::sync::Arc;
    use tokio::net::TcpListener;

    async fn spawn(app: axum::Router) -> String {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });
        format!("http://{addr}")
    }

    #[tokio::test]
    async fn well_known_returns_404_when_unconfigured_even_with_web_fallback() {
        let state = Arc::new(AppState::new().await.unwrap());
        let base = spawn(build_app_with_web(state, true)).await;
        let client = reqwest::Client::new();
        for path in [
            "/.well-known/apple-app-site-association",
            "/.well-known/assetlinks.json",
        ] {
            let resp = client.get(format!("{base}{path}")).send().await.unwrap();
            assert_eq!(resp.status(), StatusCode::NOT_FOUND, "path {path}");
        }
    }

    #[tokio::test]
    async fn well_known_serves_valid_json_and_cors_allows_capacitor_origin() {
        let mut config = AppConfig::default();
        config.security.cors_allowed_origins =
            vec!["capacitor://localhost".into(), "https://localhost".into()];
        config.app_links = AppLinksConfig {
            apple_app_ids: vec!["TEAM123456.online.sdmachine.chat".into()],
            android_package_name: "online.sdmachine.chat".into(),
            android_sha256_cert_fingerprints: vec!["AA:BB:CC".into()],
        };
        let state = Arc::new(AppState::new_with_config(&config).await.unwrap());
        let base = spawn(build_app_with_web(state, true)).await;
        let client = reqwest::Client::new();

        let aasa = client
            .get(format!("{base}/.well-known/apple-app-site-association"))
            .send()
            .await
            .unwrap();
        assert_eq!(aasa.status(), StatusCode::OK);
        assert!(aasa
            .headers()
            .get(header::CONTENT_TYPE)
            .unwrap()
            .to_str()
            .unwrap()
            .contains("application/json"));

        let assetlinks = client
            .get(format!("{base}/.well-known/assetlinks.json"))
            .send()
            .await
            .unwrap();
        assert_eq!(assetlinks.status(), StatusCode::OK);

        let preflight = client
            .request(reqwest::Method::OPTIONS, format!("{base}/api/push/config"))
            .header("origin", "capacitor://localhost")
            .header("access-control-request-method", "GET")
            .header(
                "access-control-request-headers",
                "authorization,x-room-password",
            )
            .send()
            .await
            .unwrap();
        assert_eq!(preflight.status(), StatusCode::OK);
        assert_eq!(
            preflight
                .headers()
                .get("access-control-allow-origin")
                .and_then(|v| v.to_str().ok()),
            Some("capacitor://localhost")
        );
    }
}
