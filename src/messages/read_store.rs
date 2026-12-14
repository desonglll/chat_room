//! Durable per-user chat read positions and per-message read/unread member resolution.

use chrono::{DateTime, Utc};
use serde::Serialize;
use sqlx::FromRow;
use utoipa::ToSchema;
use uuid::Uuid;

use crate::models::ReadReceipt;
use crate::state::{with_pool, AppState};

#[derive(Debug, Clone, Serialize, ToSchema)]
pub struct MessageReaderEntry {
    pub user_id: Uuid,
    pub username: String,
    pub display_name: String,
    pub avatar_emoji: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub read_at: Option<DateTime<Utc>>,
}

#[derive(Debug, Clone, Serialize, ToSchema)]
pub struct MessageReadDetails {
    pub message_id: Uuid,
    pub total_recipients: usize,
    pub read_count: usize,
    pub read_by: Vec<MessageReaderEntry>,
    pub unread_by: Vec<MessageReaderEntry>,
}

impl AppState {
    /// Advance a user's chat read cursor only when the target message is newer.
    pub async fn store_read_cursor(
        &self,
        room_id: Uuid,
        user_id: Uuid,
        message_id: Uuid,
    ) -> Result<Option<DateTime<Utc>>, sqlx::Error> {
        let now = Utc::now();
        let changed = with_pool!(self, |pool| {
            sqlx::query(
                "INSERT INTO chat_reads (room_id, user_id, message_id, read_at) \
             SELECT $1, $2, $3, $4 WHERE EXISTS (\
                 SELECT 1 FROM messages WHERE id = $5 AND room_id = $6\
             ) ON CONFLICT(room_id, user_id) DO UPDATE SET \
                 message_id = excluded.message_id, read_at = excluded.read_at \
             WHERE EXISTS (\
                 SELECT 1 FROM messages AS next, messages AS current \
                 WHERE next.id = excluded.message_id \
                   AND current.id = chat_reads.message_id \
                   AND (next.created_at > current.created_at OR \
                        (next.created_at = current.created_at AND next.id > current.id))\
             )",
            )
            .bind(room_id)
            .bind(user_id)
            .bind(message_id)
            .bind(now)
            .bind(message_id)
            .bind(room_id)
            .execute(pool)
            .await
            .map(|result| result.rows_affected())
        })?;
        Ok((changed > 0).then_some(now))
    }

    pub async fn chat_read_receipts(&self, room_id: Uuid) -> Result<Vec<ReadReceipt>, sqlx::Error> {
        let rows: Vec<ReadRow> = with_pool!(self, |pool| {
            sqlx::query_as(
                "SELECT chat_reads.user_id, users.username, chat_reads.message_id, chat_reads.read_at \
             FROM chat_reads JOIN users ON users.id = chat_reads.user_id \
             WHERE chat_reads.room_id = $1 ORDER BY LOWER(users.username)",
            )
            .bind(room_id)
            .fetch_all(pool)
            .await
        })?;
        Ok(rows.into_iter().map(ReadRow::into_receipt).collect())
    }

    /// Resolve exact read_by and unread_by active members for a specific message.
    pub async fn message_read_details(
        &self,
        room_id: Uuid,
        message_id: Uuid,
    ) -> Result<Option<MessageReadDetails>, sqlx::Error> {
        let target: Option<TargetMessageRow> = with_pool!(self, |pool| {
            sqlx::query_as(
                "SELECT messages.id, messages.sender_id, messages.created_at, chats.chat_type \
                 FROM messages JOIN chats ON chats.id = messages.room_id \
                 WHERE messages.id = $1 AND messages.room_id = $2 AND chats.deleted_at IS NULL",
            )
            .bind(message_id)
            .bind(room_id)
            .fetch_optional(pool)
            .await
        })?;
        let Some(target) = target else {
            return Ok(None);
        };
        if target.chat_type == "channel" {
            return Ok(Some(MessageReadDetails {
                message_id,
                total_recipients: 0,
                read_count: 0,
                read_by: Vec::new(),
                unread_by: Vec::new(),
            }));
        }

        let rows: Vec<MemberReadStatusRow> = with_pool!(self, |pool| {
            sqlx::query_as(
                "SELECT users.id AS user_id, users.username, users.display_name, users.avatar_emoji, \
                        chat_reads.read_at, \
                        read_msg.created_at AS cursor_created_at, \
                        read_msg.id AS cursor_message_id \
                 FROM chat_members \
                 JOIN users ON users.id = chat_members.user_id \
                 LEFT JOIN chat_reads \
                   ON chat_reads.room_id = chat_members.room_id \
                  AND chat_reads.user_id = chat_members.user_id \
                 LEFT JOIN messages AS read_msg ON read_msg.id = chat_reads.message_id \
                 WHERE chat_members.room_id = $1 AND chat_members.status = 'active' \
                 ORDER BY LOWER(users.username)",
            )
            .bind(room_id)
            .fetch_all(pool)
            .await
        })?;

        let mut read_by = Vec::new();
        let mut unread_by = Vec::new();

        for row in rows {
            if target.sender_id == Some(row.user_id) {
                continue;
            }
            let has_read = match (row.cursor_created_at, row.cursor_message_id) {
                (Some(cursor_ts), Some(cursor_id)) => {
                    cursor_ts > target.created_at
                        || (cursor_ts == target.created_at && cursor_id >= target.id)
                }
                _ => false,
            };
            if has_read {
                read_by.push(MessageReaderEntry {
                    user_id: row.user_id,
                    username: row.username,
                    display_name: row.display_name,
                    avatar_emoji: row.avatar_emoji,
                    read_at: row.read_at,
                });
            } else {
                unread_by.push(MessageReaderEntry {
                    user_id: row.user_id,
                    username: row.username,
                    display_name: row.display_name,
                    avatar_emoji: row.avatar_emoji,
                    read_at: None,
                });
            }
        }

        read_by.sort_by(|a, b| {
            b.read_at
                .cmp(&a.read_at)
                .then_with(|| a.username.to_lowercase().cmp(&b.username.to_lowercase()))
        });
        let read_count = read_by.len();
        let total_recipients = read_count + unread_by.len();

        Ok(Some(MessageReadDetails {
            message_id,
            total_recipients,
            read_count,
            read_by,
            unread_by,
        }))
    }
}

#[derive(FromRow)]
struct ReadRow {
    user_id: Uuid,
    username: String,
    message_id: Uuid,
    read_at: DateTime<Utc>,
}

impl ReadRow {
    fn into_receipt(self) -> ReadReceipt {
        ReadReceipt {
            user_id: self.user_id,
            username: self.username,
            message_id: self.message_id,
            read_at: Some(self.read_at),
        }
    }
}

#[derive(FromRow)]
struct TargetMessageRow {
    id: Uuid,
    sender_id: Option<Uuid>,
    created_at: DateTime<Utc>,
    chat_type: String,
}

#[derive(FromRow)]
struct MemberReadStatusRow {
    user_id: Uuid,
    username: String,
    display_name: String,
    avatar_emoji: String,
    read_at: Option<DateTime<Utc>>,
    cursor_created_at: Option<DateTime<Utc>>,
    cursor_message_id: Option<Uuid>,
}
