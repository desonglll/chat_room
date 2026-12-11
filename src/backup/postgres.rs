use std::{ffi::OsStr, fs, path::Path, process::Stdio, time::Duration};

use anyhow::{bail, Context, Result};
use tokio::process::Command;

use super::{
    files::{
        absolute_normalized, copy_attachment_tree, replace_attachment_files, sibling_temp_path,
        DirectoryCleanup,
    },
    package::{
        create_manifest, file_record, read_and_verify, BackupManifest, ATTACHMENTS_DIR, DUMP_FILE,
    },
    RestoreOutcome,
};
use crate::{cache::RedisCache, config::AppConfig};

pub async fn export_postgres(
    config: &AppConfig,
    database_url: &str,
    output: &Path,
) -> Result<BackupManifest> {
    let output = absolute_normalized(output)?;
    let attachments = absolute_normalized(&config.attachments.directory)?;
    if output.starts_with(attachments) {
        bail!("backup output must not be inside the attachment directory");
    }
    export_postgres_scoped(config, database_url, &output, true).await
}

pub async fn export_postgres_scoped(
    config: &AppConfig,
    database_url: &str,
    output: &Path,
    includes_files: bool,
) -> Result<BackupManifest> {
    validate_backup_config(config, includes_files)?;
    let output = absolute_normalized(output)?;
    if output.exists() {
        bail!("backup output already exists: {}", output.display());
    }
    let parent = output
        .parent()
        .context("backup output must have a parent directory")?;
    fs::create_dir_all(parent)
        .with_context(|| format!("create backup parent {}", parent.display()))?;
    let staging = sibling_temp_path(&output, "export")?;
    fs::create_dir(&staging)
        .with_context(|| format!("create backup staging {}", staging.display()))?;
    let mut cleanup = DirectoryCleanup::new(staging.clone());

    let manifest = export_into(config, database_url, &staging, includes_files).await?;
    fs::rename(&staging, &output)
        .with_context(|| format!("publish backup at {}", output.display()))?;
    cleanup.disarm();
    Ok(manifest)
}

async fn export_into(
    config: &AppConfig,
    database_url: &str,
    staging: &Path,
    includes_files: bool,
) -> Result<BackupManifest> {
    let dump = staging.join(DUMP_FILE);
    let timeout = Duration::from_secs(config.backup.timeout_secs);
    let lock_wait = format!("--lock-wait-timeout={}", config.backup.lock_wait_timeout_ms);
    let pg_env = postgres_env_from_url(database_url);

    // Use --compress=0 to avoid wasting CPU double-compressing inside the outer .tar.gz.
    run_pg_command(
        "pg_dump",
        &[
            OsStr::new("--format=custom"),
            OsStr::new("--compress=0"),
            OsStr::new(&lock_wait),
            OsStr::new("--file"),
            dump.as_os_str(),
        ],
        &pg_env,
        database_url,
        timeout,
    )
    .await
    .context("create PostgreSQL dump")?;

    // Verify custom-format dump TOC is readable before archiving/uploading.
    verify_postgres_dump(&dump, timeout.min(Duration::from_secs(120))).await?;

    let mut files = vec![file_record(&dump, Path::new(DUMP_FILE))?];
    if includes_files {
        let attachment_output = staging.join(ATTACHMENTS_DIR);
        fs::create_dir(&attachment_output).context("create attachment backup directory")?;
        let attachments = absolute_normalized(&config.attachments.directory)?;
        if attachments.exists() {
            copy_attachment_tree(
                &attachments,
                &attachment_output,
                Path::new(ATTACHMENTS_DIR),
                true,
                &mut files,
            )?;
        }
    }
    create_manifest(staging, "postgres", includes_files, files)
}

/// Read-only verification that `pg_restore --list` can parse the dump header and TOC.
pub async fn verify_postgres_dump(dump: &Path, timeout: Duration) -> Result<()> {
    let mut command = Command::new("pg_restore");
    command
        .args([OsStr::new("--list"), dump.as_os_str()])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .kill_on_drop(true);
    let output = tokio::time::timeout(timeout, command.output())
        .await
        .context("pg_restore --list timed out")?
        .context("start pg_restore --list; ensure PostgreSQL client tools are installed")?;
    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        bail!(
            "pg_restore --list failed with {}: {}",
            output.status,
            stderr.trim()
        );
    }
    Ok(())
}

pub async fn restore_postgres(
    config: &AppConfig,
    database_url: &str,
    input: &Path,
) -> Result<RestoreOutcome> {
    let input = absolute_normalized(input)?;
    let manifest = read_and_verify(&input)?;
    if manifest.database_kind != "postgres" {
        bail!("backup database kind does not match PostgreSQL");
    }
    validate_backup_config(config, manifest.includes_files)?;

    let redis_cache = if config.redis.enabled {
        Some(RedisCache::connect(&config.redis).await.context(
            "connect to Redis before restore; disable Redis explicitly if it is intentionally unavailable",
        )?)
    } else {
        None
    };
    let dump = input.join(&manifest.dump_file);
    let timeout = Duration::from_secs(config.backup.timeout_secs);
    let pg_env = postgres_env_from_url(database_url);
    run_pg_command(
        "pg_restore",
        &[
            OsStr::new("--clean"),
            OsStr::new("--if-exists"),
            OsStr::new("--no-owner"),
            OsStr::new("--no-privileges"),
            OsStr::new("--exit-on-error"),
            OsStr::new("--single-transaction"),
            dump.as_os_str(),
        ],
        &pg_env,
        database_url,
        timeout,
    )
    .await
    .context("restore PostgreSQL dump")?;

    let previous_attachments = if manifest.includes_files {
        let source = input.join(&manifest.attachments_directory);
        Some(replace_attachment_files(
            &absolute_normalized(&config.attachments.directory)?,
            &source,
        )?)
    } else {
        None
    };
    let redis_keys_cleared = match redis_cache {
        Some(cache) => cache
            .clear_all()
            .await
            .context("clear Redis cache after restore")?,
        None => 0,
    };
    Ok(RestoreOutcome {
        previous_database: None,
        previous_attachments,
        redis_keys_cleared,
        includes_files: manifest.includes_files,
    })
}

fn validate_backup_config(config: &AppConfig, includes_files: bool) -> Result<()> {
    if includes_files && config.attachments.oss.enabled {
        bail!("file backup is unavailable while attachments.oss.enabled is true");
    }
    Ok(())
}

/// Extract connection fields into PG* environment variables so the password is never
/// exposed in `/proc/<pid>/cmdline` or `ps` output.
fn postgres_env_from_url(database_url: &str) -> Option<Vec<(&'static str, String)>> {
    let parsed = reqwest::Url::parse(database_url).ok()?;
    if !matches!(parsed.scheme(), "postgres" | "postgresql") {
        return None;
    }
    let mut env = Vec::new();
    if let Some(host) = parsed.host_str() {
        env.push(("PGHOST", host.to_owned()));
    }
    if let Some(port) = parsed.port() {
        env.push(("PGPORT", port.to_string()));
    }
    if !parsed.username().is_empty() {
        env.push(("PGUSER", percent_decode_simple(parsed.username())));
    }
    if let Some(password) = parsed.password() {
        env.push(("PGPASSWORD", percent_decode_simple(password)));
    }
    let db = parsed.path().trim_start_matches('/');
    if !db.is_empty() {
        env.push(("PGDATABASE", percent_decode_simple(db)));
    }
    for (k, v) in parsed.query_pairs() {
        if k.eq_ignore_ascii_case("sslmode") && !v.is_empty() {
            env.push(("PGSSLMODE", v.into_owned()));
        }
    }
    Some(env)
}

fn percent_decode_simple(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let Ok(hex_str) = std::str::from_utf8(&bytes[i + 1..i + 3]) {
                if let Ok(val) = u8::from_str_radix(hex_str, 16) {
                    out.push(val);
                    i += 3;
                    continue;
                }
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

async fn run_pg_command(
    program: &str,
    arguments: &[&OsStr],
    pg_env: &Option<Vec<(&'static str, String)>>,
    fallback_url: &str,
    timeout: Duration,
) -> Result<()> {
    let mut command = Command::new(program);
    command.stdin(Stdio::null()).kill_on_drop(true);
    if let Some(vars) = pg_env {
        for (k, v) in vars {
            command.env(k, v);
        }
        // `pg_restore` needs `--dbname` (reads PGDATABASE when set via env).
        if program == "pg_restore" {
            if let Some((_, db)) = vars.iter().find(|(k, _)| *k == "PGDATABASE") {
                command.arg("--dbname").arg(db);
            }
        }
        command.args(arguments);
    } else {
        command.args(arguments).arg("--dbname").arg(fallback_url);
    }
    let output = tokio::time::timeout(timeout, command.output())
        .await
        .with_context(|| format!("{program} timed out after {}s", timeout.as_secs()))?
        .with_context(|| {
            format!("start {program}; ensure PostgreSQL client tools are installed")
        })?;
    if output.status.success() {
        return Ok(());
    }
    let stderr = String::from_utf8_lossy(&output.stderr);
    bail!("{program} failed with {}: {}", output.status, stderr.trim());
}

#[cfg(test)]
mod tests;
