use std::{
    fs,
    path::{Path, PathBuf},
    sync::atomic::Ordering,
    time::{Duration, Instant},
};

use anyhow::{bail, Context, Result};
use chrono::Utc;
use uuid::Uuid;

use super::{
    automation_store::{insert_run, scheduled_backup_due, BackupRun, RunInsert},
    files::{absolute_normalized, sibling_temp_path},
    oss::upload_backup_archive,
    package::file_record,
    retention::enforce_all_retention,
    BackupManifest,
};
use crate::attachments::storage::keys::backup_object_key;
use crate::state::{AppState, SharedState};

const BACKUP_LOCK_REASON: &str = "consistent backup in progress";
/// Fixed 64-bit key for PostgreSQL advisory locking across multi-replica deployments.
const PG_BACKUP_ADVISORY_LOCK_KEY: i64 = 7_421_903_118_551_201;

struct WorkCleanup(PathBuf);
impl Drop for WorkCleanup {
    fn drop(&mut self) {
        super::remove_work_directory(&self.0);
    }
}

struct FileCleanup(Option<PathBuf>);
impl FileCleanup {
    fn disarm(&mut self) {
        self.0 = None;
    }
}
impl Drop for FileCleanup {
    fn drop(&mut self) {
        if let Some(path) = self.0.take() {
            let _ = fs::remove_file(path);
        }
    }
}

pub fn ensure_scheduler(state: SharedState) {
    super::sweep_stale_work_directories(&state.config);
    if !state.config.backup.enabled
        || state
            .backup_runtime
            .scheduler_started
            .swap(true, Ordering::AcqRel)
    {
        return;
    }
    tokio::spawn(async move {
        loop {
            match scheduled_backup_due(&state).await {
                Ok(true) => {
                    let include_files = state.config.backup.include_files;
                    if let Err(error) = run_backup(&state, "scheduled", include_files).await {
                        tracing::error!("scheduled backup failed: {error:#}");
                    }
                }
                Ok(false) => {}
                Err(error) => tracing::error!("check scheduled backup due time failed: {error:#}"),
            }
            let check_minutes = state.config.backup.interval_minutes.min(5);
            tokio::time::sleep(Duration::from_secs(check_minutes.saturating_mul(60))).await;
        }
    });
}

pub async fn run_backup(
    state: &AppState,
    trigger_kind: &str,
    includes_files: bool,
) -> Result<BackupRun> {
    if !matches!(trigger_kind, "manual" | "scheduled") {
        bail!("unsupported backup trigger");
    }
    let id = Uuid::new_v4();
    let started_at = Utc::now();
    let timer = Instant::now();
    let _operation = state.lock_backup_operation().await;
    let pg_lock = try_acquire_pg_backup_lock(state).await?;
    if pg_lock.is_none()
        && matches!(
            state.database_pool(),
            crate::storage::DatabasePool::Postgres(_)
        )
    {
        bail!("another replica currently holds the PostgreSQL backup lock");
    }
    let result = create_and_publish_archive(state, id, includes_files).await;
    release_pg_backup_lock(pg_lock).await;

    let completed_at = Utc::now();
    let duration_ms = timer.elapsed().as_millis().min(i64::MAX as u128) as i64;
    let database_kind = state.database_backend();

    let row = match result {
        Ok(artifact) => {
            let row = insert_run(
                state,
                RunInsert {
                    id,
                    trigger_kind,
                    status: "succeeded",
                    database_kind,
                    includes_files,
                    artifact_path: artifact
                        .local_path
                        .map(|p| p.to_string_lossy().into_owned()),
                    remote_uri: artifact.remote_uri,
                    artifact_sha256: Some(artifact.sha256),
                    artifact_size_bytes: Some(artifact.size_bytes),
                    manifest_created_at: Some(artifact.manifest.created_at),
                    started_at,
                    completed_at,
                    duration_ms,
                    error: None,
                },
            )
            .await?;
            if let Err(error) = enforce_all_retention(state).await {
                tracing::warn!(backup_id = %id, "backup retention cleanup failed: {error:#}");
            }
            row
        }
        Err(error) => {
            tracing::error!(backup_id = %id, "backup run failed: {error:#}");
            let row = insert_run(
                state,
                RunInsert {
                    id,
                    trigger_kind,
                    status: "failed",
                    database_kind,
                    includes_files,
                    artifact_path: None,
                    remote_uri: None,
                    artifact_sha256: None,
                    artifact_size_bytes: None,
                    manifest_created_at: None,
                    started_at,
                    completed_at,
                    duration_ms,
                    error: Some("备份失败，请检查服务器日志"),
                },
            )
            .await?;
            return Err(error.context(format!("backup run {} failed", row.id)));
        }
    };
    Ok(row)
}

async fn try_acquire_pg_backup_lock(
    state: &AppState,
) -> Result<Option<sqlx::pool::PoolConnection<sqlx::Postgres>>> {
    let crate::storage::DatabasePool::Postgres(pool) = state.database_pool() else {
        return Ok(None);
    };
    let mut conn = pool.acquire().await.context("acquire PG lock connection")?;
    let acquired: bool = sqlx::query_scalar("SELECT pg_try_advisory_lock($1)")
        .bind(PG_BACKUP_ADVISORY_LOCK_KEY)
        .fetch_one(&mut *conn)
        .await
        .context("acquire PG advisory backup lock")?;
    Ok(acquired.then_some(conn))
}

async fn release_pg_backup_lock(conn: Option<sqlx::pool::PoolConnection<sqlx::Postgres>>) {
    if let Some(mut conn) = conn {
        let _ = sqlx::query("SELECT pg_advisory_unlock($1)")
            .bind(PG_BACKUP_ADVISORY_LOCK_KEY)
            .execute(&mut *conn)
            .await;
    }
}

pub async fn export_state(
    state: &AppState,
    output: &Path,
    includes_files: bool,
) -> Result<BackupManifest> {
    if includes_files && state.attachment_store().oss_enabled() {
        bail!("object storage mode does not support attachment backup");
    }
    if !includes_files {
        return export_database(state, output, false).await;
    }

    let previous_lock = state.chat_rooms_locked().await?;
    let maintenance = state.begin_maintenance();
    let _requests = state.lock_requests_for_maintenance().await;
    state.set_chat_rooms_locked(true).await?;
    state.disconnect_all_chat_rooms(BACKUP_LOCK_REASON).await;
    let _write_barrier = match state.work_queue().maintenance().await {
        Ok(permits) => permits,
        Err(_) => {
            let _ = state.set_chat_rooms_locked(previous_lock).await;
            bail!("wait for in-flight writes before backup");
        }
    };
    let result = export_database(state, output, true).await;
    let unlock = state.set_chat_rooms_locked(previous_lock).await;
    drop(maintenance);
    unlock?;
    result
}

async fn export_database(
    state: &AppState,
    output: &Path,
    includes_files: bool,
) -> Result<BackupManifest> {
    match state.database_pool() {
        crate::storage::DatabasePool::Sqlite(pool) => {
            super::export_sqlite_scoped(&state.config, pool, output, includes_files).await
        }
        crate::storage::DatabasePool::Postgres(_) => {
            super::export_postgres_scoped(
                &state.config,
                &state.config.database.postgres_url,
                output,
                includes_files,
            )
            .await
        }
    }
}

struct PublishedArtifact {
    local_path: Option<PathBuf>,
    remote_uri: Option<String>,
    sha256: String,
    size_bytes: i64,
    manifest: BackupManifest,
}

async fn create_and_publish_archive(
    state: &AppState,
    id: Uuid,
    includes_files: bool,
) -> Result<PublishedArtifact> {
    let keeps_local = state.config.backup.keeps_local();
    let resolved_oss = state
        .config
        .backup
        .resolve_oss(&state.config.attachments.oss)?;

    let work = super::create_work_directory(&state.config, "scheduled")?;
    let _cleanup = WorkCleanup(work.clone());
    let package = work.join("package");
    let manifest = export_state(state, &package, includes_files).await?;
    super::read_and_verify(&package).context("verify generated backup package")?;

    // Timestamp-first filename guarantees chronological lexicographical sorting across scopes.
    let scope = if includes_files { "complete" } else { "data" };
    let filename = format!(
        "chat-room-auto-{}-{scope}-{}.{}",
        manifest.created_at.format("%Y%m%dT%H%M%S%3fZ"),
        id.simple(),
        super::ARCHIVE_EXTENSION
    );

    let (archive_path, local_path) = if keeps_local {
        let destination = absolute_normalized(&state.config.backup.directory)?;
        let attachments = absolute_normalized(&state.config.attachments.directory)?;
        if destination.starts_with(&attachments) {
            bail!("backup directory must not be inside the attachment directory");
        }
        fs::create_dir_all(&destination)
            .with_context(|| format!("create backup destination {}", destination.display()))?;
        let artifact = destination.join(&filename);
        let staged = sibling_temp_path(&artifact, "pack")?;
        let mut staged_guard = FileCleanup(Some(staged.clone()));
        let pkg = package.clone();
        let dst = staged.clone();
        tokio::task::spawn_blocking(move || super::pack_archive(&pkg, &dst))
            .await
            .context("join backup archive task")??;
        fs::rename(&staged, &artifact).context("publish backup archive")?;
        staged_guard.disarm();
        (artifact.clone(), Some(artifact))
    } else {
        let artifact = work.join(&filename);
        let pkg = package.clone();
        let dst = artifact.clone();
        tokio::task::spawn_blocking(move || super::pack_archive(&pkg, &dst))
            .await
            .context("join backup archive task")??;
        (artifact, None)
    };

    let record = file_record(&archive_path, Path::new("archive.tar.gz"))?;
    let remote_uri = if let Some(oss) = &resolved_oss {
        let key = backup_object_key(&oss.prefix, &filename, manifest.created_at);
        upload_backup_archive(oss, &archive_path, &key).await?;
        Some(format!("oss://{}/{key}", oss.bucket))
    } else {
        None
    };

    Ok(PublishedArtifact {
        local_path,
        remote_uri,
        sha256: record.sha256,
        size_bytes: i64::try_from(record.size_bytes).unwrap_or(i64::MAX),
        manifest,
    })
}
