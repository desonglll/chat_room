//! Account-scoped unread counters and cross-chat message events.

use std::time::Duration;

use axum::{
    extract::ws::{Message, WebSocket},
    extract::{State, WebSocketUpgrade},
    response::IntoResponse,
};
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use tokio::time::{interval, timeout, MissedTickBehavior};
use uuid::Uuid;

use crate::state::SharedState;

#[derive(Deserialize)]
struct AccountAuth {
    token: Uuid,
}

#[derive(Clone, Eq, PartialEq, Serialize)]
struct ChatAccountState {
    room_id: Uuid,
    unread_count: i64,
    membership_status: String,
    membership_role: String,
    pending_join_requests: i64,
    pending_join_requested_at: Option<DateTime<Utc>>,
    is_locked: bool,
    lock_scope: Option<String>,
}

#[derive(Serialize)]
struct UnreadSnapshot {
    #[serde(rename = "type")]
    kind: &'static str,
    chats: Vec<ChatAccountState>,
}

#[derive(Serialize)]
struct SocialChanged {
    #[serde(rename = "type")]
    kind: &'static str,
    incoming_request_count: usize,
}

/// TG-1102: friends' presence for the contacts list, sent when it changes (same privacy rules
/// as `GET /api/friends/statuses`).
#[derive(Serialize)]
struct FriendStatuses<'a> {
    #[serde(rename = "type")]
    kind: &'static str,
    statuses: &'a [crate::models::UserStatusEntry],
}

/// Presence is re-read every this many refresh ticks (~3 s), not on every 750 ms tick.
const FRIEND_STATUS_EVERY: u32 = 4;

#[derive(Serialize)]
struct NotificationsChanged {
    #[serde(rename = "type")]
    kind: &'static str,
    unread_count: i64,
    latest_notification_id: Option<String>,
}

pub async fn account_ws_handler(
    ws: WebSocketUpgrade,
    State(state): State<SharedState>,
) -> impl IntoResponse {
    ws.on_upgrade(move |socket| handle_account_socket(socket, state))
}

async fn handle_account_socket(mut socket: WebSocket, state: SharedState) {
    let raw = match timeout(Duration::from_secs(10), socket.recv()).await {
        Ok(Some(Ok(Message::Text(text)))) => text,
        _ => return,
    };
    let Ok(auth) = serde_json::from_str::<AccountAuth>(&raw) else {
        return;
    };
    let user = match state.session_user(auth.token).await {
        Ok(Some(user)) => user,
        _ => return,
    };
    state.account_connected(user.id).await;
    let _ = state.touch_last_seen(user.id, Utc::now()).await;
    let mut message_cursor = match state.latest_account_message_cursor(user.id).await {
        Ok(cursor) => cursor,
        Err(error) => {
            state.account_disconnected(user.id).await;
            tracing::warn!("initialize account message cursor failed: {error}");
            return;
        }
    };

    let mut previous = None;
    let mut previous_social = None;
    let mut previous_notifications = None;
    let mut previous_presence: Option<String> = None;
    let mut ticks: u32 = 0;
    let mut refresh = interval(Duration::from_millis(750));
    refresh.set_missed_tick_behavior(MissedTickBehavior::Delay);
    loop {
        if state.maintenance_active() {
            break;
        }
        tokio::select! {
            _ = refresh.tick() => {
                // Keep mobile cellular NAT connections alive with a WebSocket Ping every ~20s.
                if ticks > 0 && ticks.is_multiple_of(27)
                    && socket.send(Message::Ping(Vec::new())).await.is_err()
                {
                    break;
                }
                if ticks > 0 && ticks.is_multiple_of(80) {
                    let _ = state.touch_last_seen(user.id, Utc::now()).await;
                }
                match state.session_active(auth.token).await {
                    Ok(true) => {}
                    Ok(false) => {
                        let _ = socket.close().await;
                        break;
                    }
                    Err(error) => {
                        tracing::warn!("validate live account session failed: {error}");
                    }
                }
                let events = match state.account_messages_after(user.id, message_cursor.as_ref()).await {
                    Ok(events) => events,
                    Err(error) => {
                        tracing::warn!("load account message events failed: {error}");
                        continue;
                    }
                };
                for (cursor, event) in events {
                    message_cursor = Some(cursor);
                    if event.sender_id == Some(user.id) {
                        continue;
                    }
                    let Ok(json) = serde_json::to_string(&event) else { continue };
                    if socket.send(Message::Text(json)).await.is_err() {
                        return;
                    }
                }
                let unread = match state.chat_unread_counts(user.id).await {
                    Ok(rows) => rows.into_iter().collect::<std::collections::HashMap<_, _>>(),
                    Err(error) => {
                        tracing::warn!("load live unread counts failed: {}", error);
                        continue;
                    }
                };
                let counts = match state.account_membership_states(user.id).await {
                    Ok(rows) => rows.into_iter().map(|(room_id, membership_status, membership_role, pending_join_requests, pending_join_requested_at, is_locked, lock_scope)| ChatAccountState {
                        room_id,
                        unread_count: if is_locked { 0 } else { unread.get(&room_id).copied().unwrap_or(0) },
                        membership_status,
                        membership_role,
                        pending_join_requests,
                        pending_join_requested_at,
                        is_locked,
                        lock_scope,
                    }).collect::<Vec<_>>(),
                    Err(error) => {
                        tracing::warn!("load live membership states failed: {}", error);
                        continue;
                    }
                };
                if previous.as_ref() != Some(&counts) {
                    previous = Some(counts.clone());
                    let payload = UnreadSnapshot { kind: "unread_counts", chats: counts };
                    let Ok(json) = serde_json::to_string(&payload) else { continue };
                    if socket.send(Message::Text(json)).await.is_err() {
                        break;
                    }
                }
                let social = match state.social_account_state(user.id).await {
                    Ok(social) => social,
                    Err(error) => {
                        tracing::warn!("load social account state failed: {error}");
                        continue;
                    }
                };
                if previous_social.as_ref() != Some(&social.fingerprint) {
                    previous_social = Some(social.fingerprint);
                    let payload = SocialChanged {
                        kind: "social_changed",
                        incoming_request_count: social.incoming_request_count,
                    };
                    let Ok(json) = serde_json::to_string(&payload) else { continue };
                    if socket.send(Message::Text(json)).await.is_err() {
                        break;
                    }
                }
                let notifications = match state.notification_account_state(user.id).await {
                    Ok(notifications) => notifications,
                    Err(error) => {
                        tracing::warn!("load notification account state failed: {error}");
                        continue;
                    }
                };
                ticks = ticks.wrapping_add(1);
                if ticks % FRIEND_STATUS_EVERY == 1 {
                    match state.friend_statuses(user.id, Utc::now()).await {
                        Ok(statuses) => {
                            let payload = FriendStatuses { kind: "friend_statuses", statuses: &statuses };
                            let Ok(json) = serde_json::to_string(&payload) else { continue };
                            if previous_presence.as_deref() != Some(json.as_str()) {
                                if socket.send(Message::Text(json.clone())).await.is_err() {
                                    break;
                                }
                                previous_presence = Some(json);
                            }
                        }
                        Err(error) => tracing::warn!("load friend statuses failed: {error}"),
                    }
                }
                if previous_notifications.as_ref() != Some(&notifications) {
                    previous_notifications = Some(notifications.clone());
                    let payload = NotificationsChanged {
                        kind: "notifications_changed",
                        unread_count: notifications.unread_count,
                        latest_notification_id: notifications.latest_notification_id,
                    };
                    let Ok(json) = serde_json::to_string(&payload) else { continue };
                    if socket.send(Message::Text(json)).await.is_err() {
                        break;
                    }
                }
            }
            frame = socket.recv() => match frame {
                Some(Ok(Message::Close(_))) | None | Some(Err(_)) => break,
                _ => {}
            }
        }
    }
    state.account_disconnected(user.id).await;
    let _ = state.touch_last_seen(user.id, Utc::now()).await;
}
