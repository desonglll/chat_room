//! Pure RFC 2104 HMAC-SHA256, RFC 3986 percent-encoding, RFC 5987 Content-Disposition,
//! and XML tag extraction used by Aliyun OSS Signature V4.

use std::collections::BTreeMap;

use anyhow::{bail, Context, Result};
use sha2::{Digest, Sha256};

/// Build an RFC 5987 Content-Disposition header value that preserves UTF-8 filenames
/// even when browsers follow cross-origin 302 redirects to OSS.
pub fn content_disposition_header(inline: bool, file_name: &str) -> String {
    let kind = if inline { "inline" } else { "attachment" };
    let clean = file_name
        .chars()
        .filter(|&c| c != '\r' && c != '\n' && c != '\0')
        .collect::<String>();
    if clean.is_empty() {
        return kind.to_owned();
    }
    let ascii_fallback: String = clean
        .chars()
        .map(|c| {
            if c.is_ascii_graphic() && !matches!(c, '"' | '\\' | ';' | '/') {
                c
            } else {
                '_'
            }
        })
        .collect();
    let utf8_encoded = percent_encode_rfc3986(&clean);
    format!("{kind}; filename=\"{ascii_fallback}\"; filename*=UTF-8''{utf8_encoded}")
}

pub(super) fn canonical_headers_for_header_auth(
    headers: &BTreeMap<String, String>,
) -> (String, String) {
    let mut canonical = String::new();
    let mut additional = Vec::new();
    for (k, v) in headers {
        canonical.push_str(k);
        canonical.push(':');
        canonical.push_str(v.trim());
        canonical.push('\n');
        if !k.starts_with("x-oss-") && k != "content-type" && k != "content-md5" {
            additional.push(k.clone());
        }
    }
    additional.sort();
    (canonical, additional.join(";"))
}

pub(super) fn canonical_query_string(query: &BTreeMap<String, Option<String>>) -> String {
    query
        .iter()
        .map(|(k, v)| match v {
            Some(val) => format!(
                "{}={}",
                percent_encode_rfc3986(k),
                percent_encode_rfc3986(val)
            ),
            None => percent_encode_rfc3986(k),
        })
        .collect::<Vec<_>>()
        .join("&")
}

pub fn encode_path(path: &str) -> String {
    path.split('/')
        .map(percent_encode_rfc3986)
        .collect::<Vec<_>>()
        .join("/")
}

pub(super) fn percent_encode_rfc3986(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for &byte in input.as_bytes() {
        if matches!(
            byte,
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~'
        ) {
            out.push(byte as char);
        } else {
            out.push_str(&format!("%{byte:02X}"));
        }
    }
    out
}

pub(super) fn derive_v4_signature(
    secret: &str,
    date: &str,
    region: &str,
    string_to_sign: &str,
) -> String {
    let k_date = hmac_sha256(format!("aliyun_v4{secret}").as_bytes(), date.as_bytes());
    let k_region = hmac_sha256(&k_date, region.as_bytes());
    let k_service = hmac_sha256(&k_region, b"oss");
    let k_signing = hmac_sha256(&k_service, b"aliyun_v4_request");
    hex::encode(hmac_sha256(&k_signing, string_to_sign.as_bytes()))
}

/// Pure RFC 2104 HMAC-SHA256 over `sha2::Sha256` (zero extra dependencies).
pub(super) fn hmac_sha256(key: &[u8], data: &[u8]) -> [u8; 32] {
    const BLOCK_LEN: usize = 64;
    let mut padded_key = [0u8; BLOCK_LEN];
    if key.len() > BLOCK_LEN {
        let digest = Sha256::digest(key);
        padded_key[..32].copy_from_slice(&digest);
    } else {
        padded_key[..key.len()].copy_from_slice(key);
    }
    let mut i_pad = [0x36u8; BLOCK_LEN];
    let mut o_pad = [0x5cu8; BLOCK_LEN];
    for idx in 0..BLOCK_LEN {
        i_pad[idx] ^= padded_key[idx];
        o_pad[idx] ^= padded_key[idx];
    }
    let mut inner = Sha256::new();
    inner.update(i_pad);
    inner.update(data);
    let inner_digest = inner.finalize();

    let mut outer = Sha256::new();
    outer.update(o_pad);
    outer.update(inner_digest);
    outer.finalize().into()
}

pub fn extract_xml_tag(xml: &str, tag: &str) -> Result<String> {
    let open = format!("<{tag}>");
    let close = format!("</{tag}>");
    let start = xml
        .find(&open)
        .with_context(|| format!("missing <{tag}> in OSS XML response"))?
        + open.len();
    let end = xml[start..]
        .find(&close)
        .with_context(|| format!("missing </{tag}> in OSS XML response"))?
        + start;
    let value = xml[start..end].trim();
    if value.is_empty() {
        bail!("empty <{tag}> in OSS XML response");
    }
    Ok(value.to_owned())
}

/// Aliyun OSS forbids `response-content-type` query overrides on default `*.aliyuncs.com`
/// endpoints (HTTP 400 InvalidRequest); custom CNAME domains still accept it.
pub(super) fn is_default_oss_endpoint(endpoint: &str) -> bool {
    reqwest::Url::parse(endpoint)
        .ok()
        .and_then(|url| {
            url.host_str().map(|host| {
                let host = host.to_ascii_lowercase();
                host == "aliyuncs.com" || host.ends_with(".aliyuncs.com")
            })
        })
        .unwrap_or(false)
}

/// Aliyun OSS blocks public-network downloads of mobile installer packages (`.apk`, `.ipa`,
/// `application/vnd.android.package-archive`) via default `*.aliyuncs.com` endpoints
/// (`ApkDownloadForbidden`, EC 0048-00000202). Custom CNAME domains are unaffected.
pub fn is_oss_restricted_package(file_name: &str, mime_type: &str) -> bool {
    if mime_type
        .trim()
        .eq_ignore_ascii_case("application/vnd.android.package-archive")
    {
        return true;
    }
    let lower = file_name.trim().to_ascii_lowercase();
    [".apk", ".aab", ".xapk", ".apks", ".ipa"]
        .iter()
        .any(|ext| lower.ends_with(ext))
}

pub(super) fn safe_oss_upload_mime(mime_type: &str, uses_default_endpoint: bool) -> &str {
    if uses_default_endpoint && is_oss_restricted_package("", mime_type) {
        "application/octet-stream"
    } else {
        mime_type
    }
}

pub(super) fn endpoint_parts(
    bucket: &str,
    raw_endpoint: &str,
    style: &str,
) -> anyhow::Result<(String, String, String)> {
    use anyhow::Context;
    let parsed = reqwest::Url::parse(raw_endpoint).context("parse OSS endpoint URL")?;
    let scheme = parsed.scheme();
    let raw_host = parsed.host_str().context("OSS endpoint missing host")?;
    let port = parsed.port().map(|p| format!(":{p}")).unwrap_or_default();
    match style {
        "path" => {
            let host = format!("{raw_host}{port}");
            Ok((format!("{scheme}://{host}"), host, format!("/{bucket}")))
        }
        "cname" => {
            let host = format!("{raw_host}{port}");
            Ok((format!("{scheme}://{host}"), host, String::new()))
        }
        _ => {
            let virtual_host = if raw_host.starts_with(&format!("{bucket}.")) {
                format!("{raw_host}{port}")
            } else {
                format!("{bucket}.{raw_host}{port}")
            };
            Ok((format!("{scheme}://{virtual_host}"), virtual_host, String::new()))
        }
    }
}
