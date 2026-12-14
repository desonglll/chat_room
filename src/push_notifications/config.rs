use serde::Deserialize;

#[derive(Clone, Debug, Default, Deserialize)]
#[serde(default)]
pub struct FcmPushConfig {
    pub enabled: bool,
    pub project_id: String,
    pub client_email: String,
    /// Service account RSA private key PEM (literal newlines or `\n`-escaped).
    pub private_key: String,
    /// Optional HTTP/HTTPS/SOCKS proxy URL for reaching Google OAuth2 / FCM APIs.
    pub proxy_url: String,
}

impl FcmPushConfig {
    pub(crate) fn private_key_pem(&self) -> String {
        self.private_key.replace("\\n", "\n")
    }

    pub(crate) fn validate(&self) -> anyhow::Result<()> {
        if !self.enabled {
            return Ok(());
        }
        if self.project_id.trim().is_empty()
            || self.client_email.trim().is_empty()
            || self.private_key.trim().is_empty()
        {
            anyhow::bail!(
                "web_push.fcm project_id, client_email and private_key are required when enabled"
            );
        }
        openssl::pkey::PKey::private_key_from_pem(self.private_key_pem().as_bytes())
            .map_err(|_| anyhow::anyhow!("web_push.fcm.private_key is not a valid PEM key"))?;
        Ok(())
    }
}

#[derive(Clone, Debug, Default, Deserialize)]
#[serde(default)]
pub struct ApnsPushConfig {
    pub enabled: bool,
    pub team_id: String,
    pub key_id: String,
    pub bundle_id: String,
    /// Apple `.p8` P-256 private key PEM (literal newlines or `\n`-escaped).
    pub private_key: String,
    pub sandbox: bool,
}

impl ApnsPushConfig {
    pub(crate) fn private_key_pem(&self) -> String {
        self.private_key.replace("\\n", "\n")
    }

    pub(crate) fn validate(&self) -> anyhow::Result<()> {
        if !self.enabled {
            return Ok(());
        }
        if self.team_id.trim().is_empty()
            || self.key_id.trim().is_empty()
            || self.bundle_id.trim().is_empty()
            || self.private_key.trim().is_empty()
        {
            anyhow::bail!("web_push.apns team_id, key_id, bundle_id and private_key are required when enabled");
        }
        openssl::pkey::PKey::private_key_from_pem(self.private_key_pem().as_bytes())
            .map_err(|_| anyhow::anyhow!("web_push.apns.private_key is not a valid PEM key"))?;
        Ok(())
    }
}

#[derive(Clone, Debug, Deserialize)]
#[serde(default)]
pub struct WebPushConfig {
    pub enabled: bool,
    pub public_key: String,
    pub private_key: String,
    pub subject: String,
    pub allowed_endpoint_hosts: Vec<String>,
    pub poll_interval_ms: u64,
    pub request_timeout_secs: u64,
    pub max_attempts: i32,
    pub fcm: FcmPushConfig,
    pub apns: ApnsPushConfig,
}

impl Default for WebPushConfig {
    fn default() -> Self {
        Self {
            enabled: false,
            public_key: String::new(),
            private_key: String::new(),
            subject: String::new(),
            allowed_endpoint_hosts: vec![
                "fcm.googleapis.com".into(),
                "updates.push.services.mozilla.com".into(),
                "web.push.apple.com".into(),
                "notify.windows.com".into(),
            ],
            poll_interval_ms: 1_000,
            request_timeout_secs: 10,
            max_attempts: 5,
            fcm: FcmPushConfig::default(),
            apns: ApnsPushConfig::default(),
        }
    }
}

impl WebPushConfig {
    pub(crate) fn any_enabled(&self) -> bool {
        self.enabled || self.fcm.enabled || self.apns.enabled
    }

    pub(crate) fn validate(&self) -> anyhow::Result<()> {
        if self.poll_interval_ms == 0 || self.poll_interval_ms > 60_000 {
            anyhow::bail!("web_push.poll_interval_ms must be between 1 and 60000");
        }
        if self.request_timeout_secs == 0 || self.request_timeout_secs > 60 {
            anyhow::bail!("web_push.request_timeout_secs must be between 1 and 60");
        }
        if !(1..=20).contains(&self.max_attempts) {
            anyhow::bail!("web_push.max_attempts must be between 1 and 20");
        }
        if self.allowed_endpoint_hosts.is_empty()
            || self.allowed_endpoint_hosts.iter().any(|host| {
                host.trim().is_empty()
                    || host.contains('/')
                    || host.contains(':')
                    || host.chars().any(char::is_whitespace)
            })
        {
            anyhow::bail!("web_push.allowed_endpoint_hosts must contain valid host names");
        }
        if self.enabled {
            if self.public_key.trim().is_empty() || self.private_key.trim().is_empty() {
                anyhow::bail!("web_push public_key and private_key are required when enabled");
            }
            if !(self.subject.starts_with("mailto:") || self.subject.starts_with("https://")) {
                anyhow::bail!("web_push.subject must use mailto: or https://");
            }
            web_push::VapidSignatureBuilder::from_base64_no_sub(&self.private_key).map_err(
                |_| anyhow::anyhow!("web_push.private_key is not a valid URL-safe VAPID key"),
            )?;
        }
        self.fcm.validate()?;
        self.apns.validate()?;
        Ok(())
    }
}
