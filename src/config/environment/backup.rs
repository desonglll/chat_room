//! `CHAT_ROOM_BACKUP_*` overrides for the `[backup]` and `[backup.oss]` sections.

use super::value::{set_parsed, set_path, set_string};
use crate::config::AppConfig;

pub(super) fn apply(config: &mut AppConfig, value: &mut impl FnMut(&str) -> Option<String>) {
    let backup = &mut config.backup;
    set_parsed(&mut backup.enabled, value("CHAT_ROOM_BACKUP_ENABLED"));
    set_parsed(
        &mut backup.interval_minutes,
        value("CHAT_ROOM_BACKUP_INTERVAL_MINUTES"),
    );
    set_parsed(
        &mut backup.retention_count,
        value("CHAT_ROOM_BACKUP_RETENTION_COUNT"),
    );
    set_string(
        &mut backup.target_backend,
        value("CHAT_ROOM_BACKUP_TARGET_BACKEND"),
    );
    set_path(&mut backup.directory, value("CHAT_ROOM_BACKUP_DIRECTORY"));
    set_parsed(
        &mut backup.include_files,
        value("CHAT_ROOM_BACKUP_INCLUDE_FILES"),
    );
    set_parsed(
        &mut backup.timeout_secs,
        value("CHAT_ROOM_BACKUP_TIMEOUT_SECS"),
    );
    set_parsed(
        &mut backup.lock_wait_timeout_ms,
        value("CHAT_ROOM_BACKUP_LOCK_WAIT_TIMEOUT_MS"),
    );

    let oss = &mut backup.oss;
    set_parsed(
        &mut oss.reuse_attachment_oss,
        value("CHAT_ROOM_BACKUP_OSS_REUSE_ATTACHMENT_OSS"),
    );
    set_string(&mut oss.endpoint, value("CHAT_ROOM_BACKUP_OSS_ENDPOINT"));
    set_string(&mut oss.bucket, value("CHAT_ROOM_BACKUP_OSS_BUCKET"));
    set_string(&mut oss.region, value("CHAT_ROOM_BACKUP_OSS_REGION"));
    set_string(
        &mut oss.access_key_id,
        value("CHAT_ROOM_BACKUP_OSS_ACCESS_KEY_ID"),
    );
    set_string(
        &mut oss.access_key_secret,
        value("CHAT_ROOM_BACKUP_OSS_ACCESS_KEY_SECRET"),
    );
    set_string(&mut oss.prefix, value("CHAT_ROOM_BACKUP_OSS_PREFIX"));
    set_parsed(
        &mut oss.retention_count,
        value("CHAT_ROOM_BACKUP_OSS_RETENTION_COUNT"),
    );
    set_parsed(
        &mut oss.operation_timeout_secs,
        value("CHAT_ROOM_BACKUP_OSS_OPERATION_TIMEOUT_SECS"),
    );
    set_string(
        &mut oss.server_side_encryption,
        value("CHAT_ROOM_BACKUP_OSS_SERVER_SIDE_ENCRYPTION"),
    );
    set_string(
        &mut oss.storage_class,
        value("CHAT_ROOM_BACKUP_OSS_STORAGE_CLASS"),
    );
}
