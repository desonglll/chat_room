//! Native Android push transport sender via Firebase Cloud Messaging HTTP v1.

use std::time::{Duration, Instant};

use openssl::pkey::{PKey, Private};
use serde_json::json;
use tokio::sync::Mutex;

use super::{
    config::FcmPushConfig,
    delivery::PushSendOutcome,
    jwt::sign_rs256_jwt,
    models::PushPayload,
};

struct CachedToken {
    token: String,
    expires_at: Instant,
}

pub(crate) struct FcmSender {
    client: reqwest::Client,
    project_id: String,
    client_email: String,
    private_key: PKey<Private>,
    oauth_cache: Mutex<Option<CachedToken>>,
}

impl FcmSender {
    pub(crate) fn new(config: &FcmPushConfig, timeout_secs: u64) -> anyhow::Result<Self> {
        let private_key = PKey::private_key_from_pem(config.private_key_pem().as_bytes())
            .map_err(|err| anyhow::anyhow!("invalid FCM RSA private key PEM: {err}"))?;
        let mut builder = reqwest::Client::builder()
            .use_rustls_tls()
            .timeout(Duration::from_secs(timeout_secs))
            .redirect(reqwest::redirect::Policy::none());
        let proxy = config.proxy_url.trim();
        if !proxy.is_empty() {
            builder = builder.proxy(reqwest::Proxy::all(proxy)?);
        }
        let client = builder.build()?;
        Ok(Self {
            client,
            project_id: config.project_id.trim().to_owned(),
            client_email: config.client_email.trim().to_owned(),
            private_key,
            oauth_cache: Mutex::new(None),
        })
    }

    async fn access_token(&self) -> anyhow::Result<String> {
        let mut guard = self.oauth_cache.lock().await;
        if let Some(cached) = guard.as_ref() {
            if Instant::now() < cached.expires_at {
                return Ok(cached.token.clone());
            }
        }
        let assertion = sign_rs256_jwt(
            &self.private_key,
            &self.client_email,
            "https://oauth2.googleapis.com/token",
            "https://www.googleapis.com/auth/firebase.messaging",
        )?;
        let resp = self
            .client
            .post("https://oauth2.googleapis.com/token")
            .form(&[
                ("grant_type", "urn:ietf:params:oauth:grant-type:jwt-bearer"),
                ("assertion", assertion.as_str()),
            ])
            .send()
            .await?;
        if !resp.status().is_success() {
            anyhow::bail!("FCM OAuth2 token exchange failed: HTTP {}", resp.status());
        }
        let body: serde_json::Value = resp.json().await?;
        let token = body["access_token"]
            .as_str()
            .ok_or_else(|| anyhow::anyhow!("FCM OAuth2 response missing access_token"))?
            .to_owned();
        let ttl = body["expires_in"]
            .as_u64()
            .unwrap_or(3600)
            .saturating_sub(120);
        *guard = Some(CachedToken {
            token: token.clone(),
            expires_at: Instant::now() + Duration::from_secs(ttl.max(60)),
        });
        Ok(token)
    }

    pub(crate) async fn send(&self, device_token: &str, payload: &PushPayload) -> PushSendOutcome {
        let access_token = match self.access_token().await {
            Ok(token) => token,
            Err(err) => {
                tracing::warn!("FCM OAuth2 access token acquisition failed: {err:#}");
                return PushSendOutcome::Retryable;
            }
        };
        let url = format!(
            "https://fcm.googleapis.com/v1/projects/{}/messages:send",
            self.project_id
        );
        let channel_id = if payload.silent {
            "messages_silent_v2"
        } else {
            "messages_urgent_v2"
        };
        let body_text = payload
            .body
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or("收到一条新消息");
        let notification_priority = if payload.silent {
            "PRIORITY_LOW"
        } else {
            "PRIORITY_MAX"
        };
        let body = json!({
            "message": {
                "token": device_token,
                "notification": {
                    "title": payload.title,
                    "body": body_text,
                },
                "data": {
                    "title": payload.title,
                    "body": body_text,
                    "url": payload.url,
                    "tag": payload.tag,
                    "silent": if payload.silent { "1" } else { "0" },
                    "channel_id": channel_id,
                },
                "android": {
                    "priority": "high",
                    "ttl": "86400s",
                    "notification": {
                        "channel_id": channel_id,
                        "notification_priority": notification_priority,
                        "default_sound": !payload.silent,
                        "default_vibrate_timings": !payload.silent,
                        "default_light_settings": !payload.silent,
                        "visibility": "PUBLIC",
                        "icon": "ic_stat_echo",
                        "color": "#2ea6ff",
                    }
                }
            }
        });
        match self
            .client
            .post(url)
            .bearer_auth(access_token)
            .json(&body)
            .send()
            .await
        {
            Ok(resp) if resp.status().is_success() => PushSendOutcome::Delivered,
            Ok(resp) => {
                let status = resp.status();
                let text = resp.text().await.unwrap_or_default();
                let outcome = classify_fcm_error(status, &text);
                tracing::warn!(%status, ?outcome, reason = %text, "FCM delivery rejected");
                outcome
            }
            Err(err) => {
                tracing::warn!("FCM delivery transport error: {err:#}");
                PushSendOutcome::Retryable
            }
        }
    }
}

pub(crate) fn classify_fcm_error(status: reqwest::StatusCode, body: &str) -> PushSendOutcome {
    if status == reqwest::StatusCode::NOT_FOUND
        || body.contains("UNREGISTERED")
        || body.contains("not a valid FCM registration token")
    {
        PushSendOutcome::Expired
    } else {
        PushSendOutcome::Retryable
    }
}
