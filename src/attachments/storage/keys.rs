//! Canonical, lifecycle-friendly OSS and local object key naming helpers.
//!
//! New objects use domain-partitioned paths (`blobs/sha256/...`, `tmp/uploads/...`,
//! `thumbs/v1/...`, `wallpapers/v1/...`) so Aliyun OSS lifecycle rules can expire
//! temporary uploads independently and hash sharding prevents partition hot spots.
//! Existing flat keys stored in the database (`<sha256>`, `av<uuid>`, `wp<uuid>`,
//! `du<uuid>`, `df<uuid>`, `<uuid>`) continue resolving to `<key[..2]>/<key>` with
//! zero breaking migrations.

use chrono::{DateTime, Utc};
use uuid::Uuid;

/// Content-addressed immutable blob key (2-level hash fan-out).
pub fn blob_key(sha256_hex: &str) -> String {
    let clean = sha256_hex.trim().to_ascii_lowercase();
    if clean.len() >= 4 && clean.bytes().all(|b| b.is_ascii_hexdigit()) {
        format!("blobs/sha256/{}/{}/{}", &clean[..2], &clean[2..4], clean)
    } else {
        clean
    }
}

/// Deterministic temporary staging key for client direct uploads (PUT or Multipart).
/// Prefix `tmp/uploads/` supports a single OSS lifecycle expiration/abort rule.
pub fn temp_upload_key(upload_id: Uuid) -> String {
    let simple = upload_id.simple().to_string();
    format!("tmp/uploads/{}/{}", &simple[..2], simple)
}

/// Content-addressed derived image thumbnail key (shared across instances).
pub fn thumbnail_key(content_hash: &str, ext: &str) -> String {
    let clean = content_hash.trim().to_ascii_lowercase();
    let ext = ext.trim().trim_start_matches('.').to_ascii_lowercase();
    if clean.len() >= 4 && clean.bytes().all(|b| b.is_ascii_hexdigit()) {
        format!(
            "thumbs/v1/{}/{}/{}_640.{}",
            &clean[..2],
            &clean[2..4],
            clean,
            ext
        )
    } else {
        format!("thumbs/v1/{clean}_640.{ext}")
    }
}

/// User wallpaper object key.
pub fn wallpaper_key(user_id: Uuid, wallpaper_id: Uuid) -> String {
    format!(
        "wallpapers/v1/{}/{}",
        user_id.simple(),
        wallpaper_id.simple()
    )
}

/// Resolve any stored `storage_key` (new hierarchical or legacy flat) into the
/// relative path under `attachments.directory` or `attachments.oss.root`.
pub fn resolve_object_key(storage_key: &str) -> String {
    let trimmed = storage_key.trim().trim_start_matches('/');
    if trimmed.contains('/') {
        // Guard against any accidental traversal segments.
        trimmed
            .split('/')
            .filter(|seg| !seg.is_empty() && *seg != "." && *seg != "..")
            .collect::<Vec<_>>()
            .join("/")
    } else if trimmed.len() >= 2 {
        format!("{}/{}", &trimmed[..2], trimmed)
    } else {
        trimmed.to_owned()
    }
}

/// Timestamp-first PostgreSQL backup object key so lexicographical listing matches
/// chronological order across `complete` and `data` scopes.
pub fn backup_object_key(prefix: &str, filename: &str, now: DateTime<Utc>) -> String {
    let clean_prefix = prefix.trim().trim_matches('/');
    let date_part = now.format("%Y/%m");
    if clean_prefix.is_empty() {
        format!("{date_part}/{filename}")
    } else {
        format!("{clean_prefix}/{date_part}/{filename}")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resolves_both_canonical_and_legacy_keys() {
        let hash = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
        assert_eq!(blob_key(hash), format!("blobs/sha256/ba/78/{hash}"));
        assert_eq!(
            resolve_object_key(&blob_key(hash)),
            format!("blobs/sha256/ba/78/{hash}")
        );
        assert_eq!(resolve_object_key(hash), format!("ba/{hash}"));
        assert_eq!(resolve_object_key("av123456"), "av/av123456");
    }
}
