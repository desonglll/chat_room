//! Real-time transparent room presence & live typing tracker + REST endpoint.

use std::collections::{HashMap, HashSet};

use axum::{
    extract::{Path, State},
    http::{HeaderMap, StatusCode},
    Json,
};
use chrono::{DateTime, Duration, Utc};
use serde::Serialize;
use sqlx::FromRow;
use utoipa::ToSchema;
use uuid::Uuid;

use crate::{
    state::{with_pool, AppState, SharedState},
    user_handlers::bearer_token,
};

#[derive(Clone, Debug)]
pub(crate) struct AccountPresenceEntry {
    pub connections: usize,
    pub connected_at: DateTime<Utc>,
    pub last_active_at: DateTime<Utc>,
}

#[derive(Clone, Debug)]
pub(crate) struct LiveTypingEntry {
    pub content: String,
    pub action: String,
    pub updated_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, ToSchema)]
pub struct RoomPresenceMember {
    pub user_id: Uuid,
    pub username: String,
    pub display_name: String,
    pub avatar_emoji: String,
    /// "in_room" | "online_elsewhere" | "offline"
    pub state: String,
    pub connected_at: Option<DateTime<Utc>>,
    pub last_active_at: Option<DateTime<Utc>>,
    pub typing_action: Option<String>,
    pub typing_content: Option<String>,
}

#[derive(Debug, Clone, Serialize, ToSchema)]
pub struct RoomPresenceSnapshot {
    pub room_id: Uuid,
    pub generated_at: DateTime<Utc>,
    pub online_in_room_count: usize,
    pub online_total_count: usize,
    pub total_members_count: usize,
    pub members: Vec<RoomPresenceMember>,
}

#[derive(FromRow)]
struct ParticipantRow {
    user_id: Uuid,
    username: String,
    display_name: String,
    avatar_emoji: String,
    last_seen_at: Option<DateTime<Utc>>,
}

impl AppState {
    /// Register an account-wide WS connection (`/ws/account` or room join).
    pub(crate) async fn account_connected(&self, user_id: Uuid) -> bool {
        let now = Utc::now();
        let mut map = self.account_presence.write().await;
        let first = !map.contains_key(&user_id);
        let entry = map.entry(user_id).or_insert(AccountPresenceEntry {
            connections: 0,
            connected_at: now,
            last_active_at: now,
        });
        entry.connections += 1;
        entry.last_active_at = now;
        first
    }

    pub(crate) async fn account_disconnected(&self, user_id: Uuid) -> bool {
        let mut map = self.account_presence.write().await;
        match map.get_mut(&user_id) {
            Some(entry) if entry.connections > 1 => {
                entry.connections -= 1;
                false
            }
            Some(_) => {
                map.remove(&user_id);
                true
            }
            None => false,
        }
    }

    pub(crate) async fn touch_account_activity(&self, user_id: Uuid) {
        let now = Utc::now();
        let mut map = self.account_presence.write().await;
        if let Some(entry) = map.get_mut(&user_id) {
            entry.last_active_at = now;
        }
    }

    pub(crate) async fn touch_room_activity(&self, room_id: Uuid, user_id: Uuid) {
        let now = Utc::now();
        {
            let mut chats = self.members.write().await;
            if let Some(cm) = chats.get_mut(&room_id).and_then(|m| m.get_mut(&user_id)) {
                cm.last_active_at = now;
                cm.member.last_active_at = Some(now);
            }
        }
        self.touch_account_activity(user_id).await;
    }

    /// Return all globally online user IDs (connected via `/ws/account` OR any `/ws/:room_id`).
    pub(crate) async fn globally_online_user_ids(&self) -> HashSet<Uuid> {
        let mut ids: HashSet<Uuid> = self.account_presence.read().await.keys().copied().collect();
        let chats = self.members.read().await;
        for room_members in chats.values() {
            ids.extend(room_members.keys().copied());
        }
        ids
    }

    pub(crate) async fn update_live_typing(
        &self,
        room_id: Uuid,
        user_id: Uuid,
        action: &str,
        content: &str,
    ) {
        let mut rooms = self.live_typing.write().await;
        if action == "cancel" || (action == "typing" && content.is_empty()) {
            if let Some(room) = rooms.get_mut(&room_id) {
                room.remove(&user_id);
                if room.is_empty() {
                    rooms.remove(&room_id);
                }
            }
            return;
        }
        let room = rooms.entry(room_id).or_default();
        room.insert(
            user_id,
            LiveTypingEntry {
                content: content.to_owned(),
                action: action.to_owned(),
                updated_at: Utc::now(),
            },
        );
    }

    pub(crate) async fn clear_live_typing(&self, room_id: Uuid, user_id: Uuid) {
        let mut rooms = self.live_typing.write().await;
        if let Some(room) = rooms.get_mut(&room_id) {
            room.remove(&user_id);
            if room.is_empty() {
                rooms.remove(&room_id);
            }
        }
    }

    pub(crate) async fn record_typing_activity(
        &self,
        room_id: Uuid,
        user_id: Uuid,
        action: &crate::models::TypingAction,
        content: &str,
    ) {
        self.touch_room_activity(room_id, user_id).await;
        let act = serde_json::to_value(action)
            .ok()
            .and_then(|v| v.as_str().map(str::to_owned))
            .unwrap_or_else(|| "typing".into());
        self.update_live_typing(room_id, user_id, &act, content)
            .await;
    }
}

pub async fn get_room_presence(
    State(state): State<SharedState>,
    Path(room_id): Path<Uuid>,
    headers: HeaderMap,
) -> Result<Json<RoomPresenceSnapshot>, StatusCode> {
    let token = bearer_token(&headers)?;
    let user = state
        .session_user(token)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
        .ok_or(StatusCode::UNAUTHORIZED)?;

    if state.chat(room_id).await.is_none() {
        return Err(StatusCode::NOT_FOUND);
    }
    if !state
        .can_read_chat(room_id, user.id)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?
    {
        return Err(StatusCode::FORBIDDEN);
    }

    let now = Utc::now();
    let participants: Vec<ParticipantRow> = with_pool!(state.as_ref(), |pool| {
        sqlx::query_as(
            "SELECT u.id AS user_id, u.username, u.display_name, u.avatar_emoji, \
               ls.last_seen_at \
             FROM chat_members cm \
             JOIN users u ON u.id = cm.user_id \
             LEFT JOIN user_last_seen ls ON ls.user_id = u.id \
             WHERE cm.room_id = $1 AND cm.status = 'active' \
             ORDER BY LOWER(u.username), u.id",
        )
        .bind(room_id)
        .fetch_all(pool)
        .await
    })
    .map_err(|err| {
        tracing::error!("load room presence participants failed: {err}");
        StatusCode::INTERNAL_SERVER_ERROR
    })?;

    let room_connected: HashMap<Uuid, (DateTime<Utc>, DateTime<Utc>)> = {
        let chats = state.members.read().await;
        chats
            .get(&room_id)
            .map(|m| {
                m.iter()
                    .map(|(uid, cm)| (*uid, (cm.connected_at, cm.last_active_at)))
                    .collect()
            })
            .unwrap_or_default()
    };

    let account_map: HashMap<Uuid, (DateTime<Utc>, DateTime<Utc>)> = {
        let map = state.account_presence.read().await;
        map.iter()
            .map(|(uid, e)| (*uid, (e.connected_at, e.last_active_at)))
            .collect()
    };

    let typing_map: HashMap<Uuid, LiveTypingEntry> = {
        let rooms = state.live_typing.read().await;
        let cutoff = now - Duration::seconds(8);
        rooms
            .get(&room_id)
            .map(|m| {
                m.iter()
                    .filter(|(_, e)| e.updated_at >= cutoff)
                    .map(|(uid, e)| (*uid, e.clone()))
                    .collect()
            })
            .unwrap_or_default()
    };

    let mut members: Vec<RoomPresenceMember> = Vec::with_capacity(participants.len());
    let mut online_in_room_count = 0usize;
    let mut online_total_count = 0usize;

    for p in participants {
        let typing = typing_map.get(&p.user_id);
        if let Some((conn_at, active_at)) = room_connected.get(&p.user_id) {
            online_in_room_count += 1;
            online_total_count += 1;
            members.push(RoomPresenceMember {
                user_id: p.user_id,
                username: p.username,
                display_name: p.display_name,
                avatar_emoji: p.avatar_emoji,
                state: "in_room".into(),
                connected_at: Some(*conn_at),
                last_active_at: Some(*active_at),
                typing_action: typing.map(|t| t.action.clone()),
                typing_content: typing.map(|t| t.content.clone()),
            });
        } else if let Some((conn_at, active_at)) = account_map.get(&p.user_id) {
            online_total_count += 1;
            members.push(RoomPresenceMember {
                user_id: p.user_id,
                username: p.username,
                display_name: p.display_name,
                avatar_emoji: p.avatar_emoji,
                state: "online_elsewhere".into(),
                connected_at: Some(*conn_at),
                last_active_at: Some(*active_at),
                typing_action: None,
                typing_content: None,
            });
        } else {
            members.push(RoomPresenceMember {
                user_id: p.user_id,
                username: p.username,
                display_name: p.display_name,
                avatar_emoji: p.avatar_emoji,
                state: "offline".into(),
                connected_at: None,
                last_active_at: p.last_seen_at,
                typing_action: None,
                typing_content: None,
            });
        }
    }

    // Sort: in_room first (most recently active first), then online_elsewhere, then offline (most recent first).
    members.sort_by(|a, b| {
        let rank = |s: &str| match s {
            "in_room" => 0,
            "online_elsewhere" => 1,
            _ => 2,
        };
        rank(&a.state)
            .cmp(&rank(&b.state))
            .then_with(|| b.last_active_at.cmp(&a.last_active_at))
            .then_with(|| a.username.to_lowercase().cmp(&b.username.to_lowercase()))
    });

    Ok(Json(RoomPresenceSnapshot {
        room_id,
        generated_at: now,
        online_in_room_count,
        online_total_count,
        total_members_count: members.len(),
        members,
    }))
}
