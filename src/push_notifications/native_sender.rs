//! Native push transport senders for Android (FCM HTTP v1) and iOS (APNs HTTP/2).

use std::time::{Duration, Instant};

use openssl::pkey::{PKey, Private};
use serde_json::json;
use tokio::sync::Mutex;

pub(crate) use super::fcm_sender::{classify_fcm_error, FcmSender};
use super::{
    config::ApnsPushConfig,
    delivery::PushSendOutcome,
    jwt::sign_es256_apns_jwt,
    models::PushPayload,
};

struct CachedToken {
    token: String,
    expires_at: Instant,
}

pub(crate) struct ApnsSender {
    client: reqwest::Client,
    team_id: String,
    key_id: String,
    bundle_id: String,
    base_url: &'static str,
    fallback_url: &'static str,
    private_key: PKey<Private>,
    jwt_cache: Mutex<Option<CachedToken>>,
}

impl ApnsSender {
    pub(crate) fn new(config: &ApnsPushConfig, timeout_secs: u64) -> anyhow::Result<Self> {
        let private_key = PKey::private_key_from_pem(config.private_key_pem().as_bytes())
            .map_err(|err| anyhow::anyhow!("invalid APNs P-256 private key PEM: {err}"))?;
        // Apple APNs strictly requires HTTP/2 over TLS ALPN (`h2`).
        // Force `use_rustls_tls()` because `native-tls` does not negotiate `h2` ALPN on Linux.
        let client = reqwest::Client::builder()
            .use_rustls_tls()
            .http2_adaptive_window(true)
            .timeout(Duration::from_secs(timeout_secs))
            .redirect(reqwest::redirect::Policy::none())
            .build()?;
        let (base_url, fallback_url) = if config.sandbox {
            ("https://api.sandbox.push.apple.com", "https://api.push.apple.com")
        } else {
            ("https://api.push.apple.com", "https://api.sandbox.push.apple.com")
        };
        Ok(Self {
            client,
            team_id: config.team_id.trim().to_owned(),
            key_id: config.key_id.trim().to_owned(),
            bundle_id: config.bundle_id.trim().to_owned(),
            base_url,
            fallback_url,
            private_key,
            jwt_cache: Mutex::new(None),
        })
    }

    async fn provider_jwt(&self) -> anyhow::Result<String> {
        let mut guard = self.jwt_cache.lock().await;
        if let Some(cached) = guard.as_ref() {
            if Instant::now() < cached.expires_at {
                return Ok(cached.token.clone());
            }
        }
        let token = sign_es256_apns_jwt(&self.private_key, &self.team_id, &self.key_id)?;
        *guard = Some(CachedToken {
            token: token.clone(),
            expires_at: Instant::now() + Duration::from_secs(45 * 60),
        });
        Ok(token)
    }

    pub(crate) async fn send(&self, device_token: &str, payload: &PushPayload) -> PushSendOutcome {
        let Ok(jwt) = self.provider_jwt().await else {
            tracing::warn!("APNs provider JWT signing failed");
            return PushSendOutcome::Retryable;
        };
        let mut aps = json!({
            "alert": {
                "title": payload.title,
                "body": payload.body.as_deref().unwrap_or(""),
            },
            "thread-id": payload.tag,
            "mutable-content": 1,
        });
        if !payload.silent {
            aps["sound"] = json!("default");
        }
        let body = json!({
            "aps": aps,
            "url": payload.url,
            "tag": payload.tag,
        });
        let collapse_id: String = payload.tag.chars().take(60).collect();

        match self.post_apns(self.base_url, device_token, &jwt, &collapse_id, &body).await {
            Ok((status, _)) if status.is_success() => PushSendOutcome::Delivered,
            Ok((status, text))
                if status == reqwest::StatusCode::BAD_REQUEST && text.contains("BadDeviceToken") =>
            {
                match self.post_apns(self.fallback_url, device_token, &jwt, &collapse_id, &body).await {
                    Ok((fb_status, _)) if fb_status.is_success() => PushSendOutcome::Delivered,
                    Ok((fb_status, fb_text)) => {
                        let outcome = classify_apns_error(fb_status, &fb_text);
                        tracing::warn!(status = %fb_status, outcome = ?outcome, reason = %fb_text, "APNs rejected on primary and fallback");
                        outcome
                    }
                    Err(err) => {
                        tracing::warn!("APNs fallback transport error: {err:#} (source: {:?})", std::error::Error::source(&err));
                        PushSendOutcome::Retryable
                    }
                }
            }
            Ok((status, text)) => {
                let outcome = classify_apns_error(status, &text);
                tracing::warn!(status = %status, outcome = ?outcome, reason = %text, "APNs delivery rejected");
                outcome
            }
            Err(err) => {
                tracing::warn!("APNs delivery transport error: {err:#} (source: {:?})", std::error::Error::source(&err));
                PushSendOutcome::Retryable
            }
        }
    }

    async fn post_apns(
        &self,
        host: &str,
        device_token: &str,
        jwt: &str,
        collapse_id: &str,
        body: &serde_json::Value,
    ) -> Result<(reqwest::StatusCode, String), reqwest::Error> {
        let url = format!("{host}/3/device/{device_token}");
        let mut req = self
            .client
            .post(url)
            .bearer_auth(jwt)
            .header("apns-topic", &self.bundle_id)
            .header("apns-push-type", "alert")
            .header("apns-priority", "10");
        if !collapse_id.is_empty() {
            req = req.header("apns-collapse-id", collapse_id);
        }
        let resp = req.json(body).send().await?;
        let status = resp.status();
        let text = resp.text().await.unwrap_or_default();
        Ok((status, text))
    }
}

pub(crate) fn classify_apns_error(status: reqwest::StatusCode, body: &str) -> PushSendOutcome {
    if status == reqwest::StatusCode::GONE
        || (status == reqwest::StatusCode::BAD_REQUEST
            && (body.contains("BadDeviceToken") || body.contains("Unregistered")))
    {
        PushSendOutcome::Expired
    } else {
        PushSendOutcome::Retryable
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn classifies_expired_vs_retryable_errors() {
        assert_eq!(
            classify_fcm_error(reqwest::StatusCode::NOT_FOUND, "UNREGISTERED"),
            PushSendOutcome::Expired
        );
        assert_eq!(
            classify_fcm_error(reqwest::StatusCode::SERVICE_UNAVAILABLE, "UNAVAILABLE"),
            PushSendOutcome::Retryable
        );
        assert_eq!(
            classify_apns_error(reqwest::StatusCode::GONE, r#"{"reason":"Unregistered"}"#),
            PushSendOutcome::Expired
        );
        assert_eq!(
            classify_apns_error(
                reqwest::StatusCode::BAD_REQUEST,
                r#"{"reason":"BadDeviceToken"}"#
            ),
            PushSendOutcome::Expired
        );
        assert_eq!(
            classify_apns_error(reqwest::StatusCode::TOO_MANY_REQUESTS, ""),
            PushSendOutcome::Retryable
        );
    }
}
