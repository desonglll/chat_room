//! Aliyun OSS upload, verification, download, and retention pruning for database backups.

use std::{path::Path, time::Duration};

use anyhow::{bail, Context, Result};
use futures_util::TryStreamExt;
use opendal::{services, EntryMode, Operator};
use tokio::{
    fs::File,
    io::{AsyncReadExt, AsyncWriteExt},
};

use crate::config::ResolvedBackupOss;

const BACKUP_OSS_CHUNK_BYTES: usize = 4 * 1024 * 1024;

pub fn build_backup_operator(oss: &ResolvedBackupOss) -> Result<Operator> {
    opendal::install_default();
    let builder = services::Oss::default()
        .endpoint(&oss.endpoint)
        .bucket(&oss.bucket)
        .access_key_id(&oss.access_key_id)
        .access_key_secret(&oss.access_key_secret)
        .server_side_encryption(&oss.server_side_encryption)
        .root("/");
    Operator::new(builder).context("build Aliyun OSS backup backend")
}

/// Stream a verified `.tar.gz` backup archive directly to OSS in 4 MiB chunks
/// and verify the uploaded byte length via `stat`.
pub async fn upload_backup_archive(
    oss: &ResolvedBackupOss,
    local_archive: &Path,
    object_key: &str,
) -> Result<u64> {
    let operator = build_backup_operator(oss)?;
    let timeout = Duration::from_secs(oss.operation_timeout_secs);
    let expected_size = tokio::fs::metadata(local_archive)
        .await
        .with_context(|| format!("stat local backup archive {}", local_archive.display()))?
        .len();

    let mut file = File::open(local_archive).await.with_context(|| {
        format!(
            "open backup archive {} for OSS upload",
            local_archive.display()
        )
    })?;
    let mut writer = tokio::time::timeout(
        timeout,
        operator
            .writer_with(object_key)
            .chunk(BACKUP_OSS_CHUNK_BYTES)
            .content_type(super::ARCHIVE_CONTENT_TYPE),
    )
    .await
    .context("open OSS backup writer timed out")?
    .context("open OSS backup writer")?;

    let mut buffer = vec![0u8; 256 * 1024];
    loop {
        let read = file
            .read(&mut buffer)
            .await
            .context("read backup archive for OSS upload")?;
        if read == 0 {
            break;
        }
        tokio::time::timeout(timeout, writer.write(buffer[..read].to_vec()))
            .await
            .context("write backup chunk to OSS timed out")?
            .context("write backup chunk to OSS")?;
    }
    tokio::time::timeout(timeout, writer.close())
        .await
        .context("finalize OSS backup upload timed out")?
        .context("finalize OSS backup upload")?;

    let meta = tokio::time::timeout(timeout, operator.stat(object_key))
        .await
        .context("verify uploaded OSS backup timed out")?
        .context("verify uploaded OSS backup")?;
    if meta.content_length() != expected_size {
        let _ = tokio::time::timeout(timeout, operator.delete(object_key)).await;
        bail!(
            "OSS backup size mismatch for {object_key}: expected {expected_size}, got {}",
            meta.content_length()
        );
    }
    Ok(expected_size)
}

/// Download a retained OSS backup archive to a local path for restore or validation.
pub async fn download_backup_archive(
    oss: &ResolvedBackupOss,
    object_key: &str,
    destination: &Path,
) -> Result<u64> {
    let operator = build_backup_operator(oss)?;
    let timeout = Duration::from_secs(oss.operation_timeout_secs);
    let reader = tokio::time::timeout(timeout, operator.reader(object_key))
        .await
        .context("open OSS backup object timed out")?
        .context("open OSS backup object")?;
    let mut stream = tokio::time::timeout(timeout, reader.into_stream(..))
        .await
        .context("stream OSS backup object timed out")?
        .context("stream OSS backup object")?;
    let mut file = File::create(destination)
        .await
        .with_context(|| format!("create {}", destination.display()))?;
    let mut total = 0u64;
    while let Some(buf) = tokio::time::timeout(timeout, stream.try_next())
        .await
        .context("read OSS backup stream timed out")?
        .context("read OSS backup stream")?
    {
        for chunk in buf {
            file.write_all(&chunk)
                .await
                .context("write downloaded backup")?;
            total += chunk.len() as u64;
        }
    }
    file.flush().await.context("flush downloaded backup")?;
    Ok(total)
}

/// Prune oldest `.tar.gz` backups under `oss.prefix` beyond `oss.retention_count`.
/// Relies on timestamp-first filenames (`chat-room-auto-YYYYMMDDTHHMMSSZ-...`) so
/// chronological ordering is exact even when scopes differ.
pub async fn enforce_oss_retention(oss: &ResolvedBackupOss) -> Result<Vec<String>> {
    let operator = build_backup_operator(oss)?;
    let timeout = Duration::from_secs(oss.operation_timeout_secs);
    let list_prefix = if oss.prefix.is_empty() {
        String::new()
    } else {
        format!("{}/", oss.prefix.trim_matches('/'))
    };
    let entries = tokio::time::timeout(timeout, operator.list_with(&list_prefix).recursive(true))
        .await
        .context("list OSS backups timed out")?
        .context("list OSS backups")?;

    let mut keys: Vec<String> = entries
        .into_iter()
        .filter(|entry| entry.metadata().mode() == EntryMode::FILE)
        .map(|entry| entry.path().to_owned())
        .filter(|path| path.ends_with(".tar.gz"))
        .collect();
    // Sort by filename (timestamp-first) so YYYY/MM folders and scopes sort chronologically.
    keys.sort_by(|a, b| {
        let fa = a.rsplit('/').next().unwrap_or(a);
        let fb = b.rsplit('/').next().unwrap_or(b);
        fa.cmp(fb).then_with(|| a.cmp(b))
    });

    let remove_count = keys.len().saturating_sub(oss.retention_count);
    let mut removed = Vec::with_capacity(remove_count);
    for key in keys.into_iter().take(remove_count) {
        tokio::time::timeout(timeout, operator.delete(&key))
            .await
            .context("delete expired OSS backup timed out")?
            .with_context(|| format!("delete expired OSS backup {key}"))?;
        removed.push(format!("oss://{}/{}", oss.bucket, key));
    }
    Ok(removed)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn backup_operator_installs_http_transport() {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
            .await
            .expect("bind ephemeral port");
        let addr = listener.local_addr().expect("local addr");
        drop(listener);

        let operator = build_backup_operator(&ResolvedBackupOss {
            endpoint: format!("http://{addr}"),
            region: Some("cn-shanghai".to_owned()),
            bucket: "echo-chat-backups-test".to_owned(),
            access_key_id: "test-ak".to_owned(),
            access_key_secret: "test-sk".to_owned(),
            prefix: "backups/postgres/test".to_owned(),
            retention_count: 7,
            operation_timeout_secs: 5,
            storage_class: "Standard".to_owned(),
            server_side_encryption: "AES256".to_owned(),
        })
        .expect("build operator");

        let err = operator
            .stat("backups/postgres/test/probe.tar.gz")
            .await
            .expect_err("closed local port should fail with transport error");
        assert_ne!(
            err.kind(),
            opendal::ErrorKind::ConfigInvalid,
            "OpenDAL HTTP transport was not installed: {err}"
        );
    }
}
