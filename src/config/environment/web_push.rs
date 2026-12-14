//! `CHAT_ROOM_WEB_PUSH_*` overrides for the `[web_push]` section.

use super::value::{set_parsed, set_string};
use crate::config::AppConfig;

pub(super) fn apply(config: &mut AppConfig, value: &mut impl FnMut(&str) -> Option<String>) {
    let web_push = &mut config.web_push;
    set_parsed(&mut web_push.enabled, value("CHAT_ROOM_WEB_PUSH_ENABLED"));
    set_string(
        &mut web_push.public_key,
        value("CHAT_ROOM_WEB_PUSH_PUBLIC_KEY"),
    );
    set_string(
        &mut web_push.private_key,
        value("CHAT_ROOM_WEB_PUSH_PRIVATE_KEY"),
    );
    set_string(&mut web_push.subject, value("CHAT_ROOM_WEB_PUSH_SUBJECT"));
    if let Some(hosts) = value("CHAT_ROOM_WEB_PUSH_ALLOWED_ENDPOINT_HOSTS") {
        web_push.allowed_endpoint_hosts = hosts
            .split(',')
            .map(str::trim)
            .filter(|host| !host.is_empty())
            .map(str::to_owned)
            .collect();
    }
    set_parsed(
        &mut web_push.poll_interval_ms,
        value("CHAT_ROOM_WEB_PUSH_POLL_INTERVAL_MS"),
    );
    set_parsed(
        &mut web_push.request_timeout_secs,
        value("CHAT_ROOM_WEB_PUSH_REQUEST_TIMEOUT_SECS"),
    );
    set_parsed(
        &mut web_push.max_attempts,
        value("CHAT_ROOM_WEB_PUSH_MAX_ATTEMPTS"),
    );
    // Native Android FCM HTTP v1
    set_parsed(&mut web_push.fcm.enabled, value("CHAT_ROOM_FCM_ENABLED"));
    set_string(
        &mut web_push.fcm.project_id,
        value("CHAT_ROOM_FCM_PROJECT_ID"),
    );
    set_string(
        &mut web_push.fcm.client_email,
        value("CHAT_ROOM_FCM_CLIENT_EMAIL"),
    );
    set_string(
        &mut web_push.fcm.private_key,
        value("CHAT_ROOM_FCM_PRIVATE_KEY"),
    );
    set_string(
        &mut web_push.fcm.proxy_url,
        value("CHAT_ROOM_FCM_PROXY").or_else(|| value("HTTPS_PROXY")),
    );
    // Native iOS APNs HTTP/2
    set_parsed(&mut web_push.apns.enabled, value("CHAT_ROOM_APNS_ENABLED"));
    set_string(&mut web_push.apns.team_id, value("CHAT_ROOM_APNS_TEAM_ID"));
    set_string(&mut web_push.apns.key_id, value("CHAT_ROOM_APNS_KEY_ID"));
    set_string(
        &mut web_push.apns.bundle_id,
        value("CHAT_ROOM_APNS_BUNDLE_ID"),
    );
    set_string(
        &mut web_push.apns.private_key,
        value("CHAT_ROOM_APNS_PRIVATE_KEY"),
    );
    set_parsed(&mut web_push.apns.sandbox, value("CHAT_ROOM_APNS_SANDBOX"));
}
