//! Local and OSS backup retention pruning (chronological across complete/data scopes).

use std::fs;

use anyhow::{Context, Result};

use super::{files::absolute_normalized, oss::enforce_oss_retention};
use crate::state::{with_pool, AppState};

pub(super) async fn enforce_all_retention(state: &AppState) -> Result<()> {
    if state.config.backup.keeps_local() {
        enforce_local_retention(state).await?;
    }
    if let Some(oss) = state
        .config
        .backup
        .resolve_oss(&state.config.attachments.oss)?
    {
        let removed = enforce_oss_retention(&oss).await?;
        for uri in removed {
            with_pool!(state, |pool| {
                sqlx::query("UPDATE backup_runs SET remote_uri = NULL WHERE remote_uri = $1")
                    .bind(&uri)
                    .execute(pool)
                    .await
                    .map(|_| ())
            })?;
        }
    }
    Ok(())
}

async fn enforce_local_retention(state: &AppState) -> Result<()> {
    let destination = absolute_normalized(&state.config.backup.directory)?;
    let Ok(entries) = fs::read_dir(&destination) else {
        return Ok(());
    };
    let mut artifacts = entries
        .filter_map(|entry| entry.ok())
        .map(|entry| entry.path())
        .filter(|path| {
            path.file_name()
                .and_then(|name| name.to_str())
                .is_some_and(|name| {
                    name.starts_with("chat-room-auto-") && name.ends_with(".tar.gz")
                })
        })
        .collect::<Vec<_>>();
    artifacts.sort_by_key(|p| {
        let mtime = fs::metadata(p).and_then(|m| m.modified()).ok();
        let name = p
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or_default()
            .to_owned();
        (mtime, name)
    });
    let remove_count = artifacts
        .len()
        .saturating_sub(state.config.backup.retention_count);
    for path in artifacts.into_iter().take(remove_count) {
        fs::remove_file(&path)
            .with_context(|| format!("remove expired backup {}", path.display()))?;
        let path = path.to_string_lossy().into_owned();
        with_pool!(state, |pool| {
            sqlx::query("UPDATE backup_runs SET artifact_path = NULL WHERE artifact_path = $1")
                .bind(&path)
                .execute(pool)
                .await
                .map(|_| ())
        })?;
    }
    Ok(())
}
