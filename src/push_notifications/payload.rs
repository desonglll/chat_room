//! The Web Push payload for notifications and direct/group messages, respecting the
//! device's chosen `PushDetailLevel` (`full` / `sender_only` / `minimal`) and per-chat
//! preview setting. TG-601: URLs are the React client's routes.

use super::models::{MessagePushContext, PushDetailLevel, PushPayload};
use crate::notifications::{NotificationKind, NotificationView};

const APP_TITLE: &str = "Echo Gate";
const MAX_BODY_CHARS: usize = 160;

fn truncate_chars(text: &str, max_chars: usize) -> String {
    let trimmed = text.trim();
    let mut out = String::new();
    for (idx, ch) in trimmed.chars().enumerate() {
        if idx >= max_chars {
            out.push('…');
            break;
        }
        out.push(ch);
    }
    out
}

fn notification_title(notification: &NotificationView) -> String {
    if let Some(room) = notification.room_name.as_deref().filter(|s| !s.is_empty()) {
        return room.to_owned();
    }
    if let Some(actor) = notification.actor.as_ref() {
        let name = if !actor.display_name.trim().is_empty() {
            actor.display_name.trim()
        } else {
            actor.username.trim()
        };
        if !name.is_empty() {
            return name.to_owned();
        }
    }
    APP_TITLE.into()
}

pub(super) fn payload_for_level(
    notification: &NotificationView,
    level: PushDetailLevel,
    preview: bool,
) -> PushPayload {
    let url = match notification.kind {
        NotificationKind::FriendRequest => "/contacts".into(),
        NotificationKind::AiRunCompleted => "/".into(),
        _ => notification
            .room_id
            .map(|room_id| {
                notification
                    .message_id
                    .map(|message_id| format!("/chat/{room_id}?message={message_id}"))
                    .unwrap_or_else(|| format!("/chat/{room_id}"))
            })
            .unwrap_or_else(|| "/".into()),
    };
    let effective = match (level, preview) {
        (PushDetailLevel::Minimal, _) => PushDetailLevel::Minimal,
        (PushDetailLevel::SenderOnly, _) | (PushDetailLevel::Full, false) => {
            PushDetailLevel::SenderOnly
        }
        (PushDetailLevel::Full, true) => PushDetailLevel::Full,
    };
    let (title, body) = match effective {
        PushDetailLevel::Full => (
            notification_title(notification),
            Some(truncate_chars(&notification.summary, MAX_BODY_CHARS)),
        ),
        PushDetailLevel::SenderOnly => (notification_title(notification), None),
        PushDetailLevel::Minimal => (APP_TITLE.into(), None),
    };
    PushPayload {
        title,
        body,
        url,
        tag: format!("notification:{}", notification.id),
        silent: false,
    }
}

#[cfg(test)]
pub(super) fn payload_for(notification: &NotificationView, show_details: bool) -> PushPayload {
    payload_for_level(
        notification,
        if show_details {
            PushDetailLevel::Full
        } else {
            PushDetailLevel::Minimal
        },
        true,
    )
}

pub(super) fn payload_for_message(
    ctx: &MessagePushContext,
    level: PushDetailLevel,
    preview: bool,
) -> PushPayload {
    let effective = match (level, preview) {
        (PushDetailLevel::Minimal, _) => PushDetailLevel::Minimal,
        (PushDetailLevel::SenderOnly, _) | (PushDetailLevel::Full, false) => {
            PushDetailLevel::SenderOnly
        }
        (PushDetailLevel::Full, true) => PushDetailLevel::Full,
    };
    let sender = if ctx.sender_label.trim().is_empty() {
        APP_TITLE
    } else {
        ctx.sender_label.trim()
    };
    let title_for_sender = if ctx.is_direct || ctx.chat_title.trim().is_empty() {
        sender.to_owned()
    } else {
        ctx.chat_title.trim().to_owned()
    };
    let raw_summary = if !ctx.content.trim().is_empty() {
        truncate_chars(&ctx.content, MAX_BODY_CHARS)
    } else if let Some(name) = ctx
        .attachment_file_name
        .as_deref()
        .filter(|s| !s.trim().is_empty())
    {
        format!("[{}]", truncate_chars(name, 80))
    } else {
        "[Media]".into()
    };
    let (title, body) = match effective {
        PushDetailLevel::Full => {
            let body = if ctx.is_direct {
                raw_summary
            } else {
                format!("{sender}: {raw_summary}")
            };
            (title_for_sender, Some(body))
        }
        PushDetailLevel::SenderOnly => (title_for_sender, None),
        PushDetailLevel::Minimal => (APP_TITLE.into(), None),
    };
    PushPayload {
        title,
        body,
        url: format!("/chat/{}?message={}", ctx.room_id, ctx.message_id),
        tag: format!("chat:{}", ctx.room_id),
        silent: false,
    }
}

#[cfg(test)]
mod tests {
    use chrono::Utc;

    use super::*;

    #[test]
    fn a_chat_notification_opens_the_message_in_the_react_client() {
        let room_id = uuid::Uuid::new_v4();
        let message_id = uuid::Uuid::new_v4();
        let view = |kind, room_id, message_id| crate::notifications::NotificationView {
            id: "n1".into(),
            kind,
            actor: None,
            room_id,
            room_name: None,
            message_id,
            run_id: None,
            summary: "s".into(),
            source_available: true,
            created_at: Utc::now(),
            read_at: None,
        };
        let mention = payload_for(
            &view(NotificationKind::Mention, Some(room_id), Some(message_id)),
            true,
        );
        assert_eq!(mention.url, format!("/chat/{room_id}?message={message_id}"));
        let chat = payload_for(&view(NotificationKind::Mention, Some(room_id), None), false);
        assert_eq!(chat.url, format!("/chat/{room_id}"));
        assert!(chat.body.is_none(), "no details unless the device opted in");
        let friend = payload_for(&view(NotificationKind::FriendRequest, None, None), true);
        assert_eq!(friend.url, "/contacts");
    }

    #[test]
    fn message_payload_respects_all_three_detail_levels() {
        let ctx = MessagePushContext {
            message_id: uuid::Uuid::new_v4(),
            room_id: uuid::Uuid::new_v4(),
            chat_title: "Secret Team".into(),
            is_direct: false,
            sender_label: "Alice".into(),
            content: "Top secret launch code".into(),
            attachment_file_name: None,
        };
        let full = payload_for_message(&ctx, PushDetailLevel::Full, true);
        assert_eq!(full.title, "Secret Team");
        assert_eq!(full.body.as_deref(), Some("Alice: Top secret launch code"));

        let sender_only = payload_for_message(&ctx, PushDetailLevel::SenderOnly, true);
        assert_eq!(sender_only.title, "Secret Team");
        assert!(sender_only.body.is_none());

        let minimal = payload_for_message(&ctx, PushDetailLevel::Minimal, true);
        assert_eq!(minimal.title, "Echo Gate");
        assert!(minimal.body.is_none());

        let no_preview = payload_for_message(&ctx, PushDetailLevel::Full, false);
        assert_eq!(no_preview.title, "Secret Team");
        assert!(no_preview.body.is_none());
    }
}
