//! Short-lived browser uploads and downloads, with verified promotion into
//! canonical `blobs/sha256/...` objects.

use std::collections::BTreeMap;

use anyhow::{bail, Context, Result};
use chrono::{DateTime, Utc};
use futures_util::TryStreamExt;
use serde::Serialize;
use sha2::{Digest, Sha256};
use utoipa::ToSchema;
use uuid::Uuid;

use super::keys::{blob_key, temp_upload_key};
use super::multipart::{CompletedUploadPart, MultipartDirectTarget};
use super::oss_v4::{content_disposition_header, is_oss_restricted_package};
use super::{object_key, AttachmentStore};

#[derive(Clone, Debug, Serialize, ToSchema)]
pub struct DirectUploadTarget {
    /// `"single_put"` or `"multipart"`.
    pub mode: String,
    pub method: String,
    pub url: String,
    pub headers: BTreeMap<String, String>,
    pub expires_at: DateTime<Utc>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub multipart: Option<MultipartDirectTarget>,
}

impl AttachmentStore {
    pub fn direct_download_enabled(&self) -> bool {
        self.direct_download_expiry.is_some() && self.oss_signer.is_some()
    }

    pub fn download_redirect_cache_secs(&self) -> u64 {
        self.download_redirect_cache_secs
    }

    /// Generate a short-lived OSS V4 presigned GET URL with RFC 5987 Content-Disposition
    /// so browsers download directly from OSS without traversing the Rust server.
    pub fn presign_download(
        &self,
        storage_key: &str,
        content_type: &str,
        inline: bool,
        file_name: &str,
    ) -> Result<Option<String>> {
        let (Some(expiry), Some(signer)) = (self.direct_download_expiry, &self.oss_signer) else {
            return Ok(None);
        };
        if signer.uses_default_presign_endpoint()
            && is_oss_restricted_package(file_name, content_type)
        {
            return Ok(None);
        }
        let disposition = content_disposition_header(inline, file_name);
        let cache_control = format!("private, max-age={}", expiry.as_secs());
        let signed = signer.presign_get(
            &object_key(storage_key),
            content_type,
            &disposition,
            Some(&cache_control),
            expiry,
        )?;
        Ok(Some(signed.url))
    }

    /// Upload a small derived object (such as a rendered thumbnail) directly to OSS.
    pub async fn put_bytes_to_oss(
        &self,
        storage_key: &str,
        bytes: Vec<u8>,
        content_type: &str,
    ) -> Result<bool> {
        let Some(operator) = &self.oss else {
            return Ok(false);
        };
        tokio::time::timeout(
            self.oss_operation_timeout,
            operator
                .write_with(&object_key(storage_key), bytes)
                .content_type(content_type),
        )
        .await
        .context("OSS put_bytes timed out")?
        .context("OSS put_bytes failed")?;
        Ok(true)
    }

    pub async fn oss_object_exists(&self, storage_key: &str) -> Result<bool> {
        let Some(operator) = &self.oss else {
            return Ok(false);
        };
        tokio::time::timeout(
            self.oss_operation_timeout,
            operator.exists(&object_key(storage_key)),
        )
        .await
        .context("OSS exists check timed out")?
        .context("OSS exists check failed")
    }

    pub async fn presign_upload(
        &self,
        upload_id: Uuid,
        mime_type: &str,
        declared_size_bytes: u64,
    ) -> Result<Option<DirectUploadTarget>> {
        let Some(expiry) = self.direct_upload_expiry else {
            return Ok(None);
        };
        let oss_key = object_key(&temp_upload_key(upload_id));

        if let Some(signer) = &self.oss_signer {
            if declared_size_bytes > self.multipart_threshold_bytes {
                return self
                    .presign_multipart_upload(
                        signer,
                        &oss_key,
                        mime_type,
                        declared_size_bytes,
                        expiry,
                    )
                    .await
                    .map(Some);
            }
            let signed = signer
                .presign_put(&oss_key, mime_type, declared_size_bytes, expiry)
                .context("sign OSS V4 single-PUT upload")?;
            return Ok(Some(DirectUploadTarget {
                mode: "single_put".into(),
                method: signed.method,
                url: signed.url,
                headers: signed.headers,
                expires_at: signed.expires_at,
                multipart: None,
            }));
        }

        let operator = self.oss.as_ref().context("OSS is not configured")?;
        let signed = operator
            .presign_write_with(&oss_key, expiry)
            .content_type(mime_type)
            .await
            .context("sign direct OSS attachment upload")?;
        let mut headers = BTreeMap::new();
        if let Some(value) = signed.header().get(axum::http::header::CONTENT_TYPE) {
            headers.insert(
                "content-type".into(),
                value
                    .to_str()
                    .context("signed OSS Content-Type is not valid text")?
                    .to_owned(),
            );
        }
        let expires_at = Utc::now()
            + chrono::Duration::from_std(expiry).context("OSS upload expiry is too large")?;
        Ok(Some(DirectUploadTarget {
            mode: "single_put".into(),
            method: signed.method().to_string(),
            url: signed.uri().to_string(),
            headers,
            expires_at,
            multipart: None,
        }))
    }

    /// Publish verified bytes under their content hash. Copy the browser-writable
    /// object to a private snapshot so a live PUT URL cannot change it during verification.
    pub async fn commit_direct(
        &self,
        upload_id: Uuid,
        expected_hash: &str,
        expected_size: i64,
        oss_upload_id: Option<&str>,
        parts: &[CompletedUploadPart],
    ) -> Result<String> {
        let operator = self.oss.as_ref().context("OSS is not configured")?;
        let oss_key = object_key(&temp_upload_key(upload_id));

        if let Some(mp_id) = oss_upload_id.filter(|s| !s.trim().is_empty()) {
            self.complete_multipart_on_oss(&oss_key, mp_id, parts)
                .await?;
        }

        let snapshot = temp_upload_key(Uuid::new_v4());
        let result = async {
            tokio::time::timeout(
                self.oss_operation_timeout,
                operator.copy(&oss_key, &snapshot),
            )
            .await
            .context("snapshot direct OSS attachment timed out")?
            .context("snapshot direct OSS attachment")?;
            self.promote_direct_snapshot(operator, &snapshot, expected_hash, expected_size)
                .await
        }
        .await;
        let _ = tokio::time::timeout(self.oss_operation_timeout, operator.delete(&snapshot)).await;
        let _ = tokio::time::timeout(self.oss_operation_timeout, operator.delete(&oss_key)).await;
        result
    }

    async fn promote_direct_snapshot(
        &self,
        operator: &opendal::Operator,
        snapshot: &str,
        expected_hash: &str,
        expected_size: i64,
    ) -> Result<String> {
        let metadata = tokio::time::timeout(self.oss_operation_timeout, operator.stat(snapshot))
            .await
            .context("stat direct OSS attachment timed out")?
            .context("stat direct OSS attachment")?;
        if metadata.content_length() != expected_size as u64 {
            bail!(
                "direct OSS attachment size mismatch: expected {expected_size}, got {}",
                metadata.content_length()
            );
        }

        let storage_key = blob_key(expected_hash);
        let target_oss_key = object_key(&storage_key);
        self.verify_direct_hash_and_mirror(operator, snapshot, &storage_key, expected_hash)
            .await?;

        let already_exists =
            tokio::time::timeout(self.oss_operation_timeout, operator.exists(&target_oss_key))
                .await
                .ok()
                .and_then(|r| r.ok())
                .unwrap_or(false);
        let promotion = if already_exists {
            Ok(())
        } else {
            match tokio::time::timeout(
                self.oss_operation_timeout,
                operator.copy(snapshot, &target_oss_key),
            )
            .await
            {
                Ok(Ok(_)) => Ok(()),
                Ok(Err(error)) if self.local_mirror_enabled && self.oss_signer.is_none() => {
                    tracing::warn!(storage_key, "direct OSS promotion failed: {error:#}");
                    Ok(())
                }
                Ok(Err(error)) => {
                    Err(anyhow::Error::new(error).context("promote direct OSS attachment"))
                }
                Err(_) => Err(anyhow::anyhow!("promote direct OSS attachment timed out")),
            }
        };
        promotion?;
        Ok(storage_key)
    }

    async fn verify_direct_hash_and_mirror(
        &self,
        operator: &opendal::Operator,
        oss_key: &str,
        storage_key: &str,
        expected_hash: &str,
    ) -> Result<()> {
        let reader = tokio::time::timeout(self.oss_operation_timeout, operator.reader(oss_key))
            .await
            .context("open direct OSS attachment timed out")?
            .context("open direct OSS attachment")?;
        let mut stream = tokio::time::timeout(self.oss_operation_timeout, reader.into_stream(..))
            .await
            .context("stream direct OSS attachment timed out")?
            .context("stream direct OSS attachment")?;
        let mut hasher = Sha256::new();
        let mut local = if self.local_mirror_enabled {
            Some(self.begin().await?)
        } else {
            None
        };
        while let Some(buffer) = tokio::time::timeout(self.oss_operation_timeout, stream.try_next())
            .await
            .context("read direct OSS attachment timed out")?
            .context("read direct OSS attachment")?
        {
            for bytes in buffer {
                hasher.update(&bytes);
                if let Some(staged) = &mut local {
                    staged.write(&bytes).await?;
                }
            }
        }
        if hex::encode(hasher.finalize()) != expected_hash {
            bail!("direct OSS attachment does not match its declared SHA-256");
        }
        if let Some(staged) = local {
            self.publish_local_staged(staged, storage_key).await?;
        }
        Ok(())
    }

    pub async fn discard_direct(&self, upload_id: Uuid) -> Result<()> {
        if self.direct_upload_expiry.is_none() {
            return Ok(());
        }
        let Some(operator) = &self.oss else {
            return Ok(());
        };
        let oss_key = object_key(&temp_upload_key(upload_id));
        match tokio::time::timeout(self.oss_operation_timeout, operator.delete(&oss_key)).await {
            Ok(Ok(())) => Ok(()),
            Ok(Err(error)) => {
                Err(anyhow::Error::new(error).context("delete direct OSS attachment"))
            }
            Err(_) => bail!("delete direct OSS attachment timed out"),
        }
    }
}

#[cfg(test)]
#[path = "direct_tests.rs"]
mod tests;
