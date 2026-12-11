//! Server-side OSS Multipart Upload control calls (`Initiate`, `Complete`, `Abort`)
//! paired with browser-direct presigned `UploadPart` URLs.

use std::collections::BTreeMap;

use anyhow::{bail, Context, Result};
use chrono::Utc;
use serde::{Deserialize, Serialize};
use utoipa::ToSchema;
use uuid::Uuid;

use super::direct::DirectUploadTarget;
use super::keys::temp_upload_key;
use super::oss_v4::{extract_xml_tag, OssV4Signer};
use super::{object_key, AttachmentStore};

#[derive(Clone, Debug, Serialize, ToSchema)]
pub struct MultipartDirectTarget {
    pub oss_upload_id: String,
    pub part_size_bytes: u64,
    pub parts: Vec<MultipartPartTarget>,
}

#[derive(Clone, Debug, Serialize, ToSchema)]
pub struct MultipartPartTarget {
    pub part_number: u32,
    pub offset: u64,
    pub size_bytes: u64,
    pub url: String,
}

#[derive(Clone, Debug, Deserialize, Serialize, ToSchema)]
pub struct CompletedUploadPart {
    pub part_number: u32,
    pub etag: String,
}

impl AttachmentStore {
    pub(super) async fn presign_multipart_upload(
        &self,
        signer: &OssV4Signer,
        oss_key: &str,
        mime_type: &str,
        total_bytes: u64,
        expiry: std::time::Duration,
    ) -> Result<DirectUploadTarget> {
        let mut query = BTreeMap::new();
        query.insert("uploads".into(), None);
        let mut extra = BTreeMap::new();
        extra.insert("content-type".into(), mime_type.to_owned());
        let (url, headers) = signer.sign_server_request("POST", oss_key, query, extra, b"")?;
        let mut req = self.http_client.post(&url);
        for (k, v) in &headers {
            if k != "host" {
                req = req.header(k.as_str(), v.as_str());
            }
        }
        let resp = req.send().await.context("initiate OSS multipart upload")?;
        let status = resp.status();
        let body = resp.text().await.unwrap_or_default();
        if !status.is_success() {
            bail!("OSS InitiateMultipartUpload failed with {status}: {body}");
        }
        let oss_upload_id = extract_xml_tag(&body, "UploadId")?;
        let part_size = self.multipart_part_size_bytes.max(5 * 1024 * 1024);
        let mut parts = Vec::new();
        let mut offset = 0u64;
        let mut part_number = 1u32;
        let mut expires_at = Utc::now();
        while offset < total_bytes {
            let size = (total_bytes - offset).min(part_size);
            let signed =
                signer.presign_upload_part(oss_key, &oss_upload_id, part_number, size, expiry)?;
            expires_at = signed.expires_at;
            parts.push(MultipartPartTarget {
                part_number,
                offset,
                size_bytes: size,
                url: signed.url,
            });
            offset += size;
            part_number += 1;
            if part_number > 10_000 {
                bail!("file exceeds OSS maximum 10,000 multipart parts");
            }
        }
        Ok(DirectUploadTarget {
            mode: "multipart".into(),
            method: "PUT".into(),
            url: String::new(),
            headers: BTreeMap::new(),
            expires_at,
            multipart: Some(MultipartDirectTarget {
                oss_upload_id,
                part_size_bytes: part_size,
                parts,
            }),
        })
    }

    pub(super) async fn complete_multipart_on_oss(
        &self,
        oss_key: &str,
        oss_upload_id: &str,
        parts: &[CompletedUploadPart],
    ) -> Result<()> {
        let signer = self
            .oss_signer
            .as_ref()
            .context("OSS V4 signer unavailable for multipart completion")?;
        if parts.is_empty() {
            bail!("multipart completion requires at least one uploaded part");
        }
        let mut sorted = parts.to_vec();
        sorted.sort_by_key(|p| p.part_number);
        let mut xml = String::from("<CompleteMultipartUpload>");
        for part in &sorted {
            let clean_etag = part.etag.trim().trim_matches('"');
            xml.push_str(&format!(
                "<Part><PartNumber>{}</PartNumber><ETag>\"{}\"</ETag></Part>",
                part.part_number, clean_etag
            ));
        }
        xml.push_str("</CompleteMultipartUpload>");

        let mut query = BTreeMap::new();
        query.insert("uploadId".into(), Some(oss_upload_id.to_owned()));
        let mut extra = BTreeMap::new();
        extra.insert("content-type".into(), "application/xml".into());
        let (url, headers) =
            signer.sign_server_request("POST", oss_key, query, extra, xml.as_bytes())?;
        let mut req = self.http_client.post(&url).body(xml);
        for (k, v) in &headers {
            if k != "host" {
                req = req.header(k.as_str(), v.as_str());
            }
        }
        let resp = req.send().await.context("complete OSS multipart upload")?;
        let status = resp.status();
        if !status.is_success() {
            let body = resp.text().await.unwrap_or_default();
            bail!("OSS CompleteMultipartUpload failed with {status}: {body}");
        }
        Ok(())
    }

    pub async fn abort_multipart_direct(&self, upload_id: Uuid, oss_upload_id: &str) -> Result<()> {
        let Some(signer) = &self.oss_signer else {
            return Ok(());
        };
        let oss_key = object_key(&temp_upload_key(upload_id));
        let mut query = BTreeMap::new();
        query.insert("uploadId".into(), Some(oss_upload_id.to_owned()));
        let (url, headers) =
            signer.sign_server_request("DELETE", &oss_key, query, BTreeMap::new(), b"")?;
        let mut req = self.http_client.delete(&url);
        for (k, v) in &headers {
            if k != "host" {
                req = req.header(k.as_str(), v.as_str());
            }
        }
        let _ = req.send().await;
        Ok(())
    }
}
