//! Aliyun OSS Signature V4 (`OSS4-HMAC-SHA256`) presigning and server auth signer.

use std::collections::BTreeMap;
use std::time::Duration;

use anyhow::{Context, Result};
use chrono::{DateTime, Utc};
use reqwest::Url;
use sha2::{Digest, Sha256};

use crate::config::OssConfig;

#[path = "oss_v4_crypto.rs"]
mod crypto;

#[cfg(test)]
use crypto::hmac_sha256;
use crypto::{
    canonical_headers_for_header_auth, canonical_query_string, derive_v4_signature, encode_path,
    is_default_oss_endpoint,
};
pub use crypto::{content_disposition_header, extract_xml_tag};

const OSS4_ALGORITHM: &str = "OSS4-HMAC-SHA256";
const UNSIGNED_PAYLOAD: &str = "UNSIGNED-PAYLOAD";

#[derive(Clone, Debug)]
pub struct OssV4Signer {
    access_key_id: String,
    access_key_secret: String,
    bucket: String,
    region: String,
    root: String,
    internal_endpoint: String,
    presign_endpoint: String,
    presign_addressing_style: String,
    server_side_encryption: String,
}

#[derive(Clone, Debug)]
pub struct PresignedRequest {
    pub method: String,
    pub url: String,
    pub headers: BTreeMap<String, String>,
    pub expires_at: DateTime<Utc>,
}

impl OssV4Signer {
    pub fn from_config(config: &OssConfig) -> Result<Self> {
        let region = config
            .infer_region()
            .context("attachments.oss.region could not be inferred from endpoint")?;
        let internal_endpoint = config.endpoint.trim().trim_end_matches('/').to_owned();
        let presign_raw = config.presign_endpoint.trim().trim_end_matches('/');
        let presign_endpoint = if presign_raw.is_empty() {
            internal_endpoint.clone()
        } else {
            presign_raw.to_owned()
        };
        let root = config.root.trim().trim_matches('/').to_owned();
        Ok(Self {
            access_key_id: config.access_key_id.trim().to_owned(),
            access_key_secret: config.access_key_secret.trim().to_owned(),
            bucket: config.bucket.trim().to_owned(),
            region,
            root,
            internal_endpoint,
            presign_endpoint,
            presign_addressing_style: config.presign_addressing_style.clone(),
            server_side_encryption: config.server_side_encryption.clone(),
        })
    }

    pub fn full_object_path(&self, relative_key: &str) -> String {
        let clean = relative_key.trim().trim_start_matches('/');
        if self.root.is_empty() {
            clean.to_owned()
        } else {
            format!("{}/{clean}", self.root)
        }
    }

    pub fn presign_put(
        &self,
        relative_key: &str,
        mime_type: &str,
        content_length: u64,
        expiry: Duration,
    ) -> Result<PresignedRequest> {
        let now = Utc::now();
        let mut signed_only = BTreeMap::new();
        signed_only.insert("content-length".into(), content_length.to_string());
        self.presign_query(
            "PUT",
            relative_key,
            BTreeMap::new(),
            self.upload_headers(mime_type),
            signed_only,
            expiry,
            now,
        )
    }

    pub(super) fn upload_headers(&self, mime_type: &str) -> BTreeMap<String, String> {
        let mut headers = BTreeMap::from([("content-type".into(), mime_type.to_owned())]);
        if !self.server_side_encryption.is_empty() {
            headers.insert(
                "x-oss-server-side-encryption".into(),
                self.server_side_encryption.clone(),
            );
        }
        headers
    }

    pub fn presign_upload_part(
        &self,
        relative_key: &str,
        oss_upload_id: &str,
        part_number: u32,
        part_length: u64,
        expiry: Duration,
    ) -> Result<PresignedRequest> {
        let now = Utc::now();
        let mut query = BTreeMap::new();
        query.insert("partNumber".into(), part_number.to_string());
        query.insert("uploadId".into(), oss_upload_id.to_owned());
        let mut signed_only = BTreeMap::new();
        signed_only.insert("content-length".into(), part_length.to_string());
        self.presign_query(
            "PUT",
            relative_key,
            query,
            BTreeMap::new(),
            signed_only,
            expiry,
            now,
        )
    }

    pub fn presign_get(
        &self,
        relative_key: &str,
        content_type: &str,
        disposition: &str,
        cache_control: Option<&str>,
        expiry: Duration,
    ) -> Result<PresignedRequest> {
        let now = Utc::now();
        let mut query = BTreeMap::new();
        if !is_default_oss_endpoint(&self.presign_endpoint) && !content_type.is_empty() {
            query.insert("response-content-type".into(), content_type.to_owned());
        }
        query.insert(
            "response-content-disposition".into(),
            disposition.to_owned(),
        );
        if let Some(cc) = cache_control {
            query.insert("response-cache-control".into(), cc.to_owned());
        }
        self.presign_query(
            "GET",
            relative_key,
            query,
            BTreeMap::new(),
            BTreeMap::new(),
            expiry,
            now,
        )
    }

    pub fn sign_server_request(
        &self,
        method: &str,
        relative_key: &str,
        query: BTreeMap<String, Option<String>>,
        extra_headers: BTreeMap<String, String>,
    ) -> Result<(String, BTreeMap<String, String>)> {
        let now = Utc::now();
        let object_path = self.full_object_path(relative_key);
        let (base_url, host, path_prefix) =
            self.endpoint_parts(&self.internal_endpoint, "virtual")?;
        let request_path = format!("{path_prefix}/{}", encode_path(&object_path));
        let amz_date = now.format("%Y%m%dT%H%M%SZ").to_string();
        let date_stamp = now.format("%Y%m%d").to_string();

        let mut headers = BTreeMap::new();
        headers.insert("host".into(), host);
        headers.insert("x-oss-date".into(), amz_date.clone());
        headers.insert("x-oss-content-sha256".into(), UNSIGNED_PAYLOAD.into());
        for (k, v) in extra_headers {
            headers.insert(k.to_ascii_lowercase(), v);
        }

        let canonical_uri = format!("/{}/{}", self.bucket, encode_path(&object_path));
        let canonical_query = canonical_query_string(&query);
        let (canonical_headers, additional_headers) = canonical_headers_for_header_auth(&headers);
        let canonical_request = format!(
            "{method}\n{canonical_uri}\n{canonical_query}\n{canonical_headers}\n{additional_headers}\n{UNSIGNED_PAYLOAD}"
        );
        let scope = format!("{date_stamp}/{}/oss/aliyun_v4_request", self.region);
        let string_to_sign = format!(
            "{OSS4_ALGORITHM}\n{amz_date}\n{scope}\n{}",
            hex::encode(Sha256::digest(canonical_request.as_bytes()))
        );
        let signature = derive_v4_signature(
            &self.access_key_secret,
            &date_stamp,
            &self.region,
            &string_to_sign,
        );
        let mut auth = format!("{OSS4_ALGORITHM} Credential={}/{scope}", self.access_key_id);
        if !additional_headers.is_empty() {
            auth.push_str(&format!(",AdditionalHeaders={additional_headers}"));
        }
        auth.push_str(&format!(",Signature={signature}"));
        headers.insert("authorization".into(), auth);

        let full_url = if canonical_query.is_empty() {
            format!("{base_url}{request_path}")
        } else {
            format!("{base_url}{request_path}?{canonical_query}")
        };
        Ok((full_url, headers))
    }

    #[allow(clippy::too_many_arguments)]
    fn presign_query(
        &self,
        method: &str,
        relative_key: &str,
        extra_query: BTreeMap<String, String>,
        client_headers: BTreeMap<String, String>,
        signed_only_headers: BTreeMap<String, String>,
        expiry: Duration,
        now: DateTime<Utc>,
    ) -> Result<PresignedRequest> {
        let expires_secs = expiry.as_secs().clamp(1, 604_800);
        let object_path = self.full_object_path(relative_key);
        let (base_url, host, path_prefix) =
            self.endpoint_parts(&self.presign_endpoint, &self.presign_addressing_style)?;
        let request_path = format!("{path_prefix}/{}", encode_path(&object_path));

        let amz_date = now.format("%Y%m%dT%H%M%SZ").to_string();
        let date_stamp = now.format("%Y%m%d").to_string();
        let scope = format!("{date_stamp}/{}/oss/aliyun_v4_request", self.region);

        let mut canonical_headers_map = BTreeMap::new();
        canonical_headers_map.insert("host".into(), host);
        let mut additional = vec!["host".to_owned()];
        for (k, v) in client_headers.iter().chain(signed_only_headers.iter()) {
            let lower = k.to_ascii_lowercase();
            canonical_headers_map.insert(lower.clone(), v.trim().to_owned());
            if !lower.starts_with("x-oss-") && lower != "content-type" && lower != "content-md5" {
                additional.push(lower);
            }
        }
        additional.sort();
        additional.dedup();
        let additional_headers = additional.join(";");

        let mut query: BTreeMap<String, Option<String>> =
            extra_query.into_iter().map(|(k, v)| (k, Some(v))).collect();
        query.insert(
            "x-oss-signature-version".into(),
            Some(OSS4_ALGORITHM.into()),
        );
        query.insert(
            "x-oss-credential".into(),
            Some(format!("{}/{scope}", self.access_key_id)),
        );
        query.insert("x-oss-date".into(), Some(amz_date.clone()));
        query.insert("x-oss-expires".into(), Some(expires_secs.to_string()));
        query.insert(
            "x-oss-additional-headers".into(),
            Some(additional_headers.clone()),
        );

        let canonical_uri = format!("/{}/{}", self.bucket, encode_path(&object_path));
        let canonical_query = canonical_query_string(&query);
        let canonical_headers: String = canonical_headers_map
            .iter()
            .map(|(k, v)| format!("{k}:{v}\n"))
            .collect();
        let canonical_request = format!(
            "{method}\n{canonical_uri}\n{canonical_query}\n{canonical_headers}\n{additional_headers}\n{UNSIGNED_PAYLOAD}"
        );
        let string_to_sign = format!(
            "{OSS4_ALGORITHM}\n{amz_date}\n{scope}\n{}",
            hex::encode(Sha256::digest(canonical_request.as_bytes()))
        );
        let signature = derive_v4_signature(
            &self.access_key_secret,
            &date_stamp,
            &self.region,
            &string_to_sign,
        );
        query.insert("x-oss-signature".into(), Some(signature));
        let final_query = canonical_query_string(&query);
        let expires_at = now
            + chrono::Duration::from_std(Duration::from_secs(expires_secs))
                .context("presign expiry overflow")?;

        Ok(PresignedRequest {
            method: method.to_owned(),
            url: format!("{base_url}{request_path}?{final_query}"),
            headers: client_headers,
            expires_at,
        })
    }

    fn endpoint_parts(&self, raw_endpoint: &str, style: &str) -> Result<(String, String, String)> {
        let parsed = Url::parse(raw_endpoint).context("parse OSS endpoint URL")?;
        let scheme = parsed.scheme();
        let raw_host = parsed.host_str().context("OSS endpoint missing host")?;
        let port = parsed.port().map(|p| format!(":{p}")).unwrap_or_default();
        match style {
            "path" => {
                let host = format!("{raw_host}{port}");
                Ok((
                    format!("{scheme}://{host}"),
                    host,
                    format!("/{}", self.bucket),
                ))
            }
            "cname" => {
                let host = format!("{raw_host}{port}");
                Ok((format!("{scheme}://{host}"), host, String::new()))
            }
            _ => {
                let virtual_host = if raw_host.starts_with(&format!("{}.", self.bucket)) {
                    format!("{raw_host}{port}")
                } else {
                    format!("{}.{raw_host}{port}", self.bucket)
                };
                Ok((
                    format!("{scheme}://{virtual_host}"),
                    virtual_host,
                    String::new(),
                ))
            }
        }
    }
}

#[cfg(test)]
#[path = "oss_v4_tests.rs"]
mod tests;
