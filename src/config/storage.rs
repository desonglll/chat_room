//! Upload limits and the attachment storage backend (local disk or Aliyun OSS).

use anyhow::{bail, Context, Result};
use serde::Deserialize;
use std::path::PathBuf;

pub const DEFAULT_MAX_UPLOAD_MIB: u64 = 512;
const BYTES_PER_MIB: u64 = 1024 * 1024;

#[derive(Clone, Debug, Deserialize)]
#[serde(default)]
pub struct UploadConfig {
    pub max_file_size_mib: u64,
    /// Per-request body cap for one chunk of a resumable upload — independent
    /// of how large the whole file is.
    pub chunk_size_mib: u64,
    /// How long an abandoned in-progress upload's staged bytes are kept
    /// before being garbage-collected.
    pub abandoned_upload_gc_hours: u64,
}

impl Default for UploadConfig {
    fn default() -> Self {
        Self {
            max_file_size_mib: DEFAULT_MAX_UPLOAD_MIB,
            chunk_size_mib: 8,
            abandoned_upload_gc_hours: 24,
        }
    }
}

impl UploadConfig {
    pub(super) fn validate(&self) -> Result<()> {
        if self.max_file_size_mib == 0 {
            bail!("uploads.max_file_size_mib must be greater than zero");
        }
        if self.chunk_size_mib == 0 {
            bail!("uploads.chunk_size_mib must be greater than zero");
        }
        // Both conversions are part of validation: a MiB value that overflows
        // `usize` must fail at startup, not on the first upload.
        self.max_upload_bytes()?;
        self.chunk_size_bytes()?;
        Ok(())
    }

    pub(super) fn max_upload_bytes(&self) -> Result<usize> {
        let bytes = self
            .max_file_size_mib
            .checked_mul(BYTES_PER_MIB)
            .context("uploads.max_file_size_mib is too large")?;
        usize::try_from(bytes).context("uploads.max_file_size_mib exceeds this platform's limit")
    }

    pub(super) fn chunk_size_bytes(&self) -> Result<usize> {
        let bytes = self
            .chunk_size_mib
            .checked_mul(BYTES_PER_MIB)
            .context("uploads.chunk_size_mib is too large")?;
        usize::try_from(bytes).context("uploads.chunk_size_mib exceeds this platform's limit")
    }
}

#[derive(Clone, Debug, Deserialize)]
#[serde(default)]
pub struct AttachmentConfig {
    /// Local staging directory — always used for in-progress (chunked) uploads
    /// regardless of `oss.enabled`, and for the final attachment bytes too
    /// when OSS is off.
    pub directory: PathBuf,
    pub oss: OssConfig,
}

impl Default for AttachmentConfig {
    fn default() -> Self {
        Self {
            directory: PathBuf::from("chat_attachments"),
            oss: OssConfig::default(),
        }
    }
}

impl AttachmentConfig {
    pub(super) fn validate(&self) -> Result<()> {
        if self.directory.as_os_str().is_empty() {
            bail!("attachments.directory must not be empty");
        }
        self.oss.validate()
    }
}

/// Aliyun OSS as the durable attachment backend, selected instead of local
/// disk when enabled. Disabled by default — local disk keeps working exactly
/// as before either way.
#[derive(Clone, Debug, Deserialize)]
#[serde(default)]
pub struct OssConfig {
    pub enabled: bool,
    /// Keep a durable local copy and use it when the OSS object is unavailable.
    pub local_mirror_enabled: bool,
    /// Let browsers upload directly with a short-lived, object-scoped signed URL.
    pub direct_upload_enabled: bool,
    /// Let browsers download media via short-lived 302 presigned OSS URLs.
    pub direct_download_enabled: bool,
    pub presign_expiry_secs: u64,
    pub download_presign_expiry_secs: u64,
    pub download_redirect_cache_secs: u64,
    pub operation_timeout_secs: u64,
    /// Files strictly larger than this threshold (MiB) use OSS multipart direct upload.
    pub multipart_threshold_mib: u64,
    /// Part size (MiB) for OSS multipart direct uploads (5..=100 MiB).
    pub multipart_part_size_mib: u64,
    /// Optional browser-reachable endpoint when the server uses an internal endpoint.
    pub presign_endpoint: String,
    /// OpenDAL addressing style for `presign_endpoint`: virtual, path, or cname.
    pub presign_addressing_style: String,
    /// Optional region ID (e.g. `cn-shanghai`); inferred from `endpoint` when omitted.
    pub region: String,
    pub endpoint: String,
    pub bucket: String,
    pub access_key_id: String,
    pub access_key_secret: String,
    /// Key prefix inside the bucket.
    pub root: String,
    /// Optional server-side encryption: `""`, `"AES256"`, or `"KMS"`.
    pub server_side_encryption: String,
}

impl Default for OssConfig {
    fn default() -> Self {
        Self {
            enabled: false,
            local_mirror_enabled: false,
            direct_upload_enabled: false,
            direct_download_enabled: false,
            presign_expiry_secs: 900,
            download_presign_expiry_secs: 900,
            download_redirect_cache_secs: 300,
            operation_timeout_secs: 30,
            multipart_threshold_mib: 32,
            multipart_part_size_mib: 8,
            presign_endpoint: String::new(),
            presign_addressing_style: "virtual".into(),
            region: String::new(),
            endpoint: String::new(),
            bucket: String::new(),
            access_key_id: String::new(),
            access_key_secret: String::new(),
            root: "/".into(),
            server_side_encryption: String::new(),
        }
    }
}

/// Validate Aliyun OSS / S3 DNS-compliant bucket naming (3-63 chars, lowercase
/// alphanumeric and hyphens only, no underscores or dots).
pub fn validate_oss_bucket_name(bucket: &str, field: &str) -> Result<()> {
    let trimmed = bucket.trim();
    if trimmed.is_empty() {
        bail!("{field} is required");
    }
    let bytes = trimmed.as_bytes();
    if !(3..=63).contains(&bytes.len()) {
        bail!("{field} must be between 3 and 63 characters");
    }
    let is_alnum = |b: u8| b.is_ascii_lowercase() || b.is_ascii_digit();
    if !is_alnum(bytes[0]) || !is_alnum(bytes[bytes.len() - 1]) {
        bail!("{field} must start and end with a lowercase letter or digit");
    }
    if !bytes.iter().all(|&b| is_alnum(b) || b == b'-') {
        bail!("{field} may contain only lowercase letters, digits, and hyphens");
    }
    Ok(())
}

/// Validate an OSS key prefix (`root` / `prefix`) contains no traversal or backslashes.
pub fn validate_oss_prefix(prefix: &str, field: &str) -> Result<()> {
    if prefix.contains('\\') || prefix.split('/').any(|seg| seg == "..") {
        bail!("{field} must not contain '..' or backslashes");
    }
    Ok(())
}

/// Infer Aliyun OSS region from an endpoint like `https://oss-cn-shanghai.aliyuncs.com`
/// or `https://oss-cn-shanghai-internal.aliyuncs.com`.
pub fn infer_oss_region(explicit: &str, endpoint: &str) -> Option<String> {
    let explicit = explicit.trim();
    if !explicit.is_empty() {
        return Some(explicit.to_owned());
    }
    let parsed = reqwest::Url::parse(endpoint.trim()).ok()?;
    let host = parsed.host_str()?;
    let label = host.split('.').next()?;
    let region = label
        .strip_prefix("oss-")?
        .strip_suffix("-internal")
        .unwrap_or_else(|| label.strip_prefix("oss-").unwrap_or(""));
    (!region.is_empty()).then(|| region.to_owned())
}

impl OssConfig {
    pub fn infer_region(&self) -> Option<String> {
        infer_oss_region(&self.region, &self.endpoint)
    }

    pub fn multipart_threshold_bytes(&self) -> u64 {
        self.multipart_threshold_mib.saturating_mul(BYTES_PER_MIB)
    }

    pub fn multipart_part_size_bytes(&self) -> u64 {
        self.multipart_part_size_mib.saturating_mul(BYTES_PER_MIB)
    }

    /// Public browser-reachable origin for CSP (`connect-src`, `img-src`, `media-src`)
    /// when direct upload or direct download is enabled.
    pub fn browser_origin(&self) -> Option<String> {
        if !self.enabled || (!self.direct_upload_enabled && !self.direct_download_enabled) {
            return None;
        }
        let raw = if !self.presign_endpoint.trim().is_empty() {
            self.presign_endpoint.trim()
        } else {
            self.endpoint.trim()
        };
        let url = reqwest::Url::parse(raw).ok()?;
        let scheme = url.scheme();
        if !matches!(scheme, "http" | "https") {
            return None;
        }
        let host = url.host_str()?;
        let effective_host = if self.presign_addressing_style == "virtual"
            && !self.bucket.trim().is_empty()
            && !host.starts_with(&format!("{}.", self.bucket.trim()))
        {
            format!("{}.{host}", self.bucket.trim())
        } else {
            host.to_owned()
        };
        let port = url.port().map(|p| format!(":{p}")).unwrap_or_default();
        Some(format!("{scheme}://{effective_host}{port}"))
    }

    fn validate(&self) -> Result<()> {
        if self.enabled {
            if self.endpoint.trim().is_empty() {
                bail!("attachments.oss.endpoint is required when attachments.oss.enabled is true");
            }
            validate_oss_bucket_name(&self.bucket, "attachments.oss.bucket")?;
            validate_oss_prefix(&self.root, "attachments.oss.root")?;
            if self.access_key_id.trim().is_empty() {
                bail!(
                    "attachments.oss.access_key_id is required when attachments.oss.enabled is true"
                );
            }
            if self.access_key_secret.trim().is_empty() {
                bail!("attachments.oss.access_key_secret is required when attachments.oss.enabled is true");
            }
        }
        if self.direct_upload_enabled && !self.enabled {
            bail!("attachments.oss.direct_upload_enabled requires attachments.oss.enabled");
        }
        if self.direct_download_enabled && !self.enabled {
            bail!("attachments.oss.direct_download_enabled requires attachments.oss.enabled");
        }
        if !(60..=3600).contains(&self.presign_expiry_secs) {
            bail!("attachments.oss.presign_expiry_secs must be between 60 and 3600");
        }
        if !(60..=3600).contains(&self.download_presign_expiry_secs) {
            bail!("attachments.oss.download_presign_expiry_secs must be between 60 and 3600");
        }
        if self.download_redirect_cache_secs > self.download_presign_expiry_secs {
            bail!("attachments.oss.download_redirect_cache_secs must not exceed download_presign_expiry_secs");
        }
        if !(1..=300).contains(&self.operation_timeout_secs) {
            bail!("attachments.oss.operation_timeout_secs must be between 1 and 300");
        }
        if !(5..=1024).contains(&self.multipart_threshold_mib) {
            bail!("attachments.oss.multipart_threshold_mib must be between 5 and 1024");
        }
        if !(5..=100).contains(&self.multipart_part_size_mib) {
            bail!("attachments.oss.multipart_part_size_mib must be between 5 and 100");
        }
        if !matches!(
            self.presign_addressing_style.as_str(),
            "virtual" | "path" | "cname"
        ) {
            bail!("attachments.oss.presign_addressing_style must be virtual, path, or cname");
        }
        if !matches!(self.server_side_encryption.as_str(), "" | "AES256" | "KMS") {
            bail!("attachments.oss.server_side_encryption must be empty, AES256, or KMS");
        }
        Ok(())
    }
}
