use std::path::PathBuf;

use anyhow::{bail, Result};
use serde::Deserialize;

use super::storage::{infer_oss_region, validate_oss_bucket_name, validate_oss_prefix, OssConfig};

#[derive(Clone, Debug, Deserialize)]
#[serde(default)]
pub struct BackupConfig {
    pub enabled: bool,
    pub interval_minutes: u64,
    pub retention_count: usize,
    /// Backup persistence target: `"local"`, `"oss"`, or `"local+oss"`.
    pub target_backend: String,
    pub directory: PathBuf,
    pub include_files: bool,
    /// Hard timeout (seconds) for `pg_dump` / `pg_restore` subprocesses.
    pub timeout_secs: u64,
    /// PostgreSQL `--lock-wait-timeout` in milliseconds.
    pub lock_wait_timeout_ms: u64,
    pub oss: BackupOssConfig,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(default)]
pub struct BackupOssConfig {
    /// When true, falls back to `[attachments.oss]` credentials/endpoint/bucket if omitted here.
    pub reuse_attachment_oss: bool,
    pub endpoint: String,
    pub bucket: String,
    pub region: String,
    pub access_key_id: String,
    pub access_key_secret: String,
    /// Logical key prefix inside the backup bucket (e.g. `backups/postgres/prod`).
    pub prefix: String,
    /// Maximum number of retained backup archives in OSS.
    pub retention_count: usize,
    /// Per-operation timeout (seconds) for OSS backup uploads/deletes.
    pub operation_timeout_secs: u64,
    /// Server-side encryption: `""`, `"AES256"`, or `"KMS"`.
    pub server_side_encryption: String,
    /// Storage class hint: `"Standard"`, `"IA"`, or `"Archive"`.
    pub storage_class: String,
}

#[derive(Clone, Debug)]
pub struct ResolvedBackupOss {
    pub endpoint: String,
    pub bucket: String,
    pub region: Option<String>,
    pub access_key_id: String,
    pub access_key_secret: String,
    pub prefix: String,
    pub retention_count: usize,
    pub operation_timeout_secs: u64,
    pub server_side_encryption: String,
    pub storage_class: String,
}

impl Default for BackupConfig {
    fn default() -> Self {
        Self {
            enabled: false,
            interval_minutes: 24 * 60,
            retention_count: 7,
            target_backend: "local".into(),
            directory: PathBuf::from("chat_backups"),
            include_files: false,
            timeout_secs: 1800,
            lock_wait_timeout_ms: 60_000,
            oss: BackupOssConfig::default(),
        }
    }
}

impl Default for BackupOssConfig {
    fn default() -> Self {
        Self {
            reuse_attachment_oss: false,
            endpoint: String::new(),
            bucket: String::new(),
            region: String::new(),
            access_key_id: String::new(),
            access_key_secret: String::new(),
            prefix: "backups/postgres/prod".into(),
            retention_count: 14,
            operation_timeout_secs: 120,
            server_side_encryption: "AES256".into(),
            storage_class: "Standard".into(),
        }
    }
}

impl BackupConfig {
    pub fn uses_oss(&self) -> bool {
        matches!(self.target_backend.as_str(), "oss" | "local+oss")
    }

    pub fn keeps_local(&self) -> bool {
        matches!(self.target_backend.as_str(), "local" | "local+oss")
    }

    pub fn resolve_oss(&self, attachment_oss: &OssConfig) -> Result<Option<ResolvedBackupOss>> {
        if !self.uses_oss() {
            return Ok(None);
        }
        let pick = |own: &str, fallback: &str| -> String {
            if !own.trim().is_empty() {
                own.trim().to_owned()
            } else if self.oss.reuse_attachment_oss {
                fallback.trim().to_owned()
            } else {
                String::new()
            }
        };
        let endpoint = pick(&self.oss.endpoint, &attachment_oss.endpoint);
        let bucket = pick(&self.oss.bucket, &attachment_oss.bucket);
        let access_key_id = pick(&self.oss.access_key_id, &attachment_oss.access_key_id);
        let access_key_secret = pick(
            &self.oss.access_key_secret,
            &attachment_oss.access_key_secret,
        );
        let region_raw = pick(&self.oss.region, &attachment_oss.region);
        let prefix = self.oss.prefix.trim().trim_matches('/').to_owned();

        if endpoint.is_empty() {
            bail!("backup.oss.endpoint is required when backup.target_backend uses oss");
        }
        validate_oss_bucket_name(&bucket, "backup.oss.bucket")?;
        validate_oss_prefix(&prefix, "backup.oss.prefix")?;
        if access_key_id.is_empty() {
            bail!("backup.oss.access_key_id is required when backup.target_backend uses oss");
        }
        if access_key_secret.is_empty() {
            bail!("backup.oss.access_key_secret is required when backup.target_backend uses oss");
        }
        Ok(Some(ResolvedBackupOss {
            region: infer_oss_region(&region_raw, &endpoint),
            endpoint,
            bucket,
            access_key_id,
            access_key_secret,
            prefix,
            retention_count: self.oss.retention_count,
            operation_timeout_secs: self.oss.operation_timeout_secs,
            server_side_encryption: self.oss.server_side_encryption.clone(),
            storage_class: self.oss.storage_class.clone(),
        }))
    }

    pub(super) fn validate(&self, attachment_oss: &OssConfig) -> Result<()> {
        if self.interval_minutes == 0 {
            bail!("backup.interval_minutes must be greater than zero");
        }
        if self.retention_count == 0 || self.retention_count > 10_000 {
            bail!("backup.retention_count must be between 1 and 10000");
        }
        if !matches!(self.target_backend.as_str(), "local" | "oss" | "local+oss") {
            bail!("backup.target_backend must be local, oss, or local+oss");
        }
        if self.directory.as_os_str().is_empty() {
            bail!("backup.directory must not be empty");
        }
        if !(30..=86_400).contains(&self.timeout_secs) {
            bail!("backup.timeout_secs must be between 30 and 86400");
        }
        if !(1_000..=600_000).contains(&self.lock_wait_timeout_ms) {
            bail!("backup.lock_wait_timeout_ms must be between 1000 and 600000");
        }
        if self.enabled && self.include_files && attachment_oss.enabled {
            bail!("backup.include_files is unavailable with OSS attachments");
        }
        if self.oss.retention_count == 0 || self.oss.retention_count > 10_000 {
            bail!("backup.oss.retention_count must be between 1 and 10000");
        }
        if !(5..=3600).contains(&self.oss.operation_timeout_secs) {
            bail!("backup.oss.operation_timeout_secs must be between 5 and 3600");
        }
        if !matches!(
            self.oss.server_side_encryption.as_str(),
            "" | "AES256" | "KMS"
        ) {
            bail!("backup.oss.server_side_encryption must be empty, AES256, or KMS");
        }
        if !matches!(
            self.oss.storage_class.as_str(),
            "Standard" | "IA" | "Archive"
        ) {
            bail!("backup.oss.storage_class must be Standard, IA, or Archive");
        }
        if self.uses_oss() {
            let _ = self.resolve_oss(attachment_oss)?;
        }
        Ok(())
    }
}
