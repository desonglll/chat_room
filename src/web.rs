//! Browser client assets built by Vite from build.rs and embedded in the binary.

use std::collections::HashMap;
use std::sync::LazyLock;

use axum::{
    extract::Path,
    http::{header, HeaderMap, HeaderValue, StatusCode},
    response::{IntoResponse, Response},
};
use sha2::{Digest, Sha256};

const INDEX_HTML: &str = include_str!(concat!(env!("OUT_DIR"), "/web/index.html"));
const FAVICON: &str = include_str!(concat!(env!("OUT_DIR"), "/web/favicon.svg"));
const ICON_SPRITE: &str = include_str!(concat!(env!("OUT_DIR"), "/web/icons/icon-sprite.svg"));
const ECHO_GATE: &str = include_str!(concat!(env!("OUT_DIR"), "/web/brand/echo-gate.svg"));
const EMOJI_DATA_ZH: &str = include_str!(concat!(env!("OUT_DIR"), "/web/emoji-data-zh.json"));
const THEME_BOOTSTRAP: &str = include_str!(concat!(env!("OUT_DIR"), "/web/theme-bootstrap.js"));
const WEB_MANIFEST: &str = include_str!(concat!(env!("OUT_DIR"), "/web/manifest.webmanifest"));
const SERVICE_WORKER: &str = include_str!(concat!(env!("OUT_DIR"), "/web/sw.js"));
const PWA_ICON_192: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/web/pwa-192.png"));
const PWA_ICON_512: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/web/pwa-512.png"));
include!(concat!(env!("OUT_DIR"), "/web_assets.rs"));

/// O(1) lookup table for Vite-hashed assets under `/assets/*`.
static ASSET_MAP: LazyLock<HashMap<&'static str, (&'static str, &'static [u8])>> =
    LazyLock::new(|| {
        GENERATED_ASSETS
            .iter()
            .map(|&(name, content_type, source)| (name, (content_type, source)))
            .collect()
    });

/// Stable ETag for `/emoji-data-zh.json` so `emoji-picker-element` avoids hashing over HTTP.
static EMOJI_ETAG: LazyLock<String> = LazyLock::new(|| {
    let digest = hex::encode(Sha256::digest(EMOJI_DATA_ZH.as_bytes()));
    format!("\"{}\"", &digest[..16])
});

pub async fn index() -> impl IntoResponse {
    asset("text/html; charset=utf-8", "no-cache", INDEX_HTML)
}

pub async fn bundled_asset(Path(path): Path<String>) -> Response {
    ASSET_MAP
        .get(path.as_str())
        .map(|&(content_type, source)| {
            // Vite assets are content-hashed (`name-HASH.js` / `.css`) and safe to cache forever.
            asset_bytes(content_type, "public, max-age=31536000, immutable", source)
        })
        .unwrap_or_else(|| StatusCode::NOT_FOUND.into_response())
}

pub async fn favicon() -> impl IntoResponse {
    asset("image/svg+xml", "public, max-age=86400", FAVICON)
}

pub async fn icon_sprite() -> impl IntoResponse {
    asset("image/svg+xml", "public, max-age=86400", ICON_SPRITE)
}

pub async fn echo_gate() -> impl IntoResponse {
    asset("image/svg+xml", "public, max-age=86400", ECHO_GATE)
}

pub async fn emoji_data_zh(headers: HeaderMap) -> Response {
    let etag = EMOJI_ETAG.as_str();
    if headers
        .get(header::IF_NONE_MATCH)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.trim() == etag)
    {
        return (
            StatusCode::NOT_MODIFIED,
            [
                (header::ETAG, HeaderValue::from_str(etag).unwrap()),
                (
                    header::CACHE_CONTROL,
                    HeaderValue::from_static("public, max-age=86400"),
                ),
            ],
        )
            .into_response();
    }
    (
        [
            (
                header::CONTENT_TYPE,
                HeaderValue::from_static("application/json"),
            ),
            (
                header::CACHE_CONTROL,
                HeaderValue::from_static("public, max-age=86400"),
            ),
            (header::ETAG, HeaderValue::from_str(etag).unwrap()),
        ],
        EMOJI_DATA_ZH,
    )
        .into_response()
}

pub async fn theme_bootstrap() -> impl IntoResponse {
    asset(
        "text/javascript; charset=utf-8",
        "public, max-age=86400",
        THEME_BOOTSTRAP,
    )
}

pub async fn manifest() -> impl IntoResponse {
    asset(
        "application/manifest+json; charset=utf-8",
        "no-cache",
        WEB_MANIFEST,
    )
}

pub async fn service_worker() -> impl IntoResponse {
    (
        [
            (header::CONTENT_TYPE, "text/javascript; charset=utf-8"),
            (header::CACHE_CONTROL, "no-cache"),
            (
                header::HeaderName::from_static("service-worker-allowed"),
                "/",
            ),
        ],
        SERVICE_WORKER,
    )
}

pub async fn pwa_icon_192() -> Response {
    asset_bytes("image/png", "public, max-age=86400", PWA_ICON_192)
}

pub async fn pwa_icon_512() -> Response {
    asset_bytes("image/png", "public, max-age=86400", PWA_ICON_512)
}

fn asset(
    content_type: &'static str,
    cache_control: &'static str,
    source: &'static str,
) -> impl IntoResponse {
    (
        [
            (header::CONTENT_TYPE, content_type),
            (header::CACHE_CONTROL, cache_control),
        ],
        source,
    )
}

fn asset_bytes(
    content_type: &'static str,
    cache_control: &'static str,
    source: &'static [u8],
) -> Response {
    (
        [
            (header::CONTENT_TYPE, content_type),
            (header::CACHE_CONTROL, cache_control),
        ],
        source,
    )
        .into_response()
}
