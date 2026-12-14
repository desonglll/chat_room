use anyhow::{bail, Result};
use serde::Deserialize;

/// Configuration for iOS Universal Links (`apple-app-site-association`) and
/// Android App Links (`assetlinks.json`) served under `/.well-known/*`.
#[derive(Clone, Debug, Default, Deserialize)]
#[serde(default)]
pub struct AppLinksConfig {
    /// Apple `<TEAM_ID>.<BUNDLE_ID>` entries, e.g. `ABCDE12345.online.sdmachine.chat`.
    pub apple_app_ids: Vec<String>,
    /// Android application package name, e.g. `online.sdmachine.chat`.
    pub android_package_name: String,
    /// Android signing certificate SHA-256 fingerprints (`AA:BB:...`).
    pub android_sha256_cert_fingerprints: Vec<String>,
}

impl AppLinksConfig {
    pub(super) fn validate(&self) -> Result<()> {
        for app_id in &self.apple_app_ids {
            let trimmed = app_id.trim();
            if trimmed.is_empty()
                || !trimmed.contains('.')
                || trimmed.chars().any(char::is_whitespace)
            {
                bail!("app_links.apple_app_ids entries must use <TEAM_ID>.<BUNDLE_ID> format");
            }
        }
        if !self.android_sha256_cert_fingerprints.is_empty()
            && self.android_package_name.trim().is_empty()
        {
            bail!(
                "app_links.android_package_name is required when android_sha256_cert_fingerprints is set"
            );
        }
        for fp in &self.android_sha256_cert_fingerprints {
            let trimmed = fp.trim();
            if trimmed.is_empty() || trimmed.chars().any(char::is_whitespace) {
                bail!("app_links.android_sha256_cert_fingerprints must not contain whitespace");
            }
        }
        Ok(())
    }
}
