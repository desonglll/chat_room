//! Outbound WebSocket events, database polling, and heartbeat delivery.

use std::time::{Duration, Instant};

use axum::extract::ws::{Message, WebSocket};
use futures_util::{stream::SplitSink, SinkExt};
use tokio::{
    sync::broadcast,
    task::JoinHandle,
    time::{interval, MissedTickBehavior},
};
use uuid::Uuid;

use crate::accounts::privacy::PresenceFilter;
use crate::message_store::MessageCursor;
use crate::messages::actions::{EditCursor, RecallCursor};
use crate::models::ChatMessage;
use crate::realtime::protocol::{advance_message_cursor, frame_visible_to, stored_message_to_chat};
use crate::realtime::system_lock::close_if_locked;
use crate::state::{ChatEvent, SharedState};

use super::ws::send_json;

/// Heartbeats refresh the persisted last-seen (TG-505) at most this often per connection,
/// so a crash leaves it at most this stale for an account that was online.
const LAST_SEEN_REFRESH: Duration = Duration::from_secs(60);

pub(super) struct OutboundCursors {
    pub messages: Option<MessageCursor>,
    /// TG-604: messages that committed behind the cursor.
    pub late: super::late_commits::LateCommits,
    pub recalls: Option<RecallCursor>,
    pub edits: Option<EditCursor>,
}

pub(super) fn spawn_chat_forwarder(
    state: SharedState,
    room_id: Uuid,
    user_id: Uuid,
    session_id: Uuid,
    mut sink: SplitSink<WebSocket, Message>,
    mut chat_messages: broadcast::Receiver<ChatEvent>,
    mut cursors: OutboundCursors,
) -> JoinHandle<()> {
    let poll_interval = Duration::from_millis(state.realtime_config().poll_interval_ms);
    let heartbeat_interval = Duration::from_secs(state.realtime_config().heartbeat_interval_secs);
    let message_poll_limit = state.realtime_config().message_poll_limit;
    tokio::spawn(async move {
        let mut message_poll = interval(poll_interval);
        let mut heartbeat = interval(heartbeat_interval);
        message_poll.set_missed_tick_behavior(MissedTickBehavior::Delay);
        heartbeat.set_missed_tick_behavior(MissedTickBehavior::Delay);
        heartbeat.tick().await;
        let mut presence = PresenceFilter::new(user_id, room_id);
        let mut last_seen_refreshed = Instant::now();

        loop {
            tokio::select! {
                event = chat_messages.recv() => match event {
                    Ok(ChatEvent::Message(message)) => {
                        let Some(message) = presence.apply(&state, *message).await else {
                            continue;
                        };
                        if frame_visible_to(&message, user_id) {
                            advance_message_cursor(&mut cursors.messages, &message);
                            if let ChatMessage::Broadcast {
                                message_id,
                                timestamp,
                                ..
                            } = &message
                            {
                                cursors.late.sent(*message_id, *timestamp);
                            }
                            if send_json(&mut sink, &message).await.is_err() {
                                break;
                            }
                        }
                    }
                    Ok(ChatEvent::Disconnect { reason }) => {
                        let _ = send_json(
                            &mut sink,
                            &ChatMessage::System { content: reason, members: None, participants: None },
                        ).await;
                        let _ = sink.close().await;
                        break;
                    }
                    Ok(ChatEvent::DisconnectUser { user_id: target_id, reason }) => {
                        if target_id == user_id {
                            let _ = send_json(
                                &mut sink,
                                &ChatMessage::System { content: reason, members: None, participants: None },
                            ).await;
                            let _ = sink.close().await;
                            break;
                        }
                    }
                    Err(broadcast::error::RecvError::Lagged(count)) => {
                        tracing::warn!("client lagged by {} messages", count);
                    }
                    Err(broadcast::error::RecvError::Closed) => break,
                },
                _ = message_poll.tick() => {
                    if !poll_database_updates(
                        &state,
                        room_id,
                        user_id,
                        session_id,
                        message_poll_limit,
                        &mut cursors,
                        &mut sink,
                    ).await {
                        return;
                    }
                },
                _ = heartbeat.tick() => {
                    if close_if_locked(&state, room_id, &mut sink).await {
                        return;
                    }
                    if sink.send(Message::Ping(Vec::new())).await.is_err() {
                        break;
                    }
                    if last_seen_refreshed.elapsed() >= LAST_SEEN_REFRESH {
                        last_seen_refreshed = Instant::now();
                        if let Err(error) = state.touch_last_seen(user_id, chrono::Utc::now()).await {
                            tracing::warn!("refresh last-seen failed: {error}");
                        }
                    }
                },
            }
        }
    })
}

async fn poll_database_updates(
    state: &SharedState,
    room_id: Uuid,
    user_id: Uuid,
    session_id: Uuid,
    limit: i64,
    cursors: &mut OutboundCursors,
    sink: &mut SplitSink<WebSocket, Message>,
) -> bool {
    match state.session_active(session_id).await {
        Ok(true) => {}
        Ok(false) => {
            let _ = send_json(
                sink,
                &ChatMessage::System {
                    content: "session revoked".into(),
                    members: None,
                    participants: None,
                },
            )
            .await;
            let _ = sink.close().await;
            return false;
        }
        Err(error) => tracing::warn!("validate live chat session failed: {error}"),
    }

    match state.is_chat_participant(room_id, user_id).await {
        Ok(true) => {}
        Ok(false) => {
            let _ = send_json(
                sink,
                &ChatMessage::System {
                    content: "membership left".into(),
                    members: None,
                    participants: None,
                },
            )
            .await;
            let _ = sink.close().await;
            return false;
        }
        Err(error) => tracing::warn!("check chat membership failed: {}", error),
    }

    match state
        .messages_after(room_id, cursors.messages.as_ref(), limit, Some(user_id))
        .await
    {
        Ok(messages) => {
            for message in messages {
                cursors.messages = Some(MessageCursor {
                    created_at: message.created_at,
                    id: message.id,
                });
                cursors.late.sent(message.id, message.created_at);
                if send_json(sink, &stored_message_to_chat(message))
                    .await
                    .is_err()
                {
                    return false;
                }
            }
        }
        Err(error) => tracing::warn!("poll chat messages failed: {}", error),
    }
    if let Some(cursor_at) = cursors.messages.as_ref().map(|cursor| cursor.created_at) {
        match cursors
            .late
            .missed(state, room_id, cursor_at, user_id)
            .await
        {
            Ok(missed) => {
                for message in missed {
                    if send_json(sink, &stored_message_to_chat(message))
                        .await
                        .is_err()
                    {
                        return false;
                    }
                }
            }
            Err(error) => tracing::warn!("poll late-committed messages failed: {error}"),
        }
    }
    match state
        .recalls_after(room_id, cursors.recalls.as_ref(), limit)
        .await
    {
        Ok(recalls) => {
            for recalled in recalls {
                cursors.recalls = Some(recalled.clone());
                if send_json(
                    sink,
                    &ChatMessage::MessageRecalled {
                        message_id: recalled.id,
                        recalled_at: recalled.recalled_at,
                    },
                )
                .await
                .is_err()
                {
                    return false;
                }
            }
        }
        Err(error) => tracing::warn!("poll recalled messages failed: {}", error),
    }
    match state
        .edits_after(room_id, cursors.edits.as_ref(), limit)
        .await
    {
        Ok(edits) => {
            for edited in edits {
                cursors.edits = Some(edited.clone());
                if send_json(
                    sink,
                    &ChatMessage::MessageEdited {
                        message_id: edited.id,
                        content: edited.content,
                        edited_at: edited.edited_at,
                        entities: edited.entities,
                    },
                )
                .await
                .is_err()
                {
                    return false;
                }
            }
        }
        Err(error) => tracing::warn!("poll edited messages failed: {}", error),
    }
    true
}
