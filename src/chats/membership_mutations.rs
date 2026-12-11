//! Membership invitations, approvals, removals, and role changes.

use chrono::Utc;
use uuid::Uuid;

use crate::models::ChatMembership;
use crate::state::{with_pool, AppState};

impl AppState {
    pub async fn invite_chat_member(
        &self,
        room_id: Uuid,
        invited_by: Uuid,
        username: &str,
    ) -> Result<Option<ChatMembership>, sqlx::Error> {
        let user_id: Option<Uuid> = with_pool!(self, |pool| {
            sqlx::query_scalar("SELECT id FROM users WHERE LOWER(username) = LOWER($1)")
                .bind(username)
                .fetch_optional(pool)
                .await
        })?;
        let Some(user_id) = user_id else {
            return Ok(None);
        };
        if self.chat_banned(room_id, user_id).await? {
            return Ok(None);
        }
        let now = Utc::now();
        with_pool!(self, |pool| {
            sqlx::query(
                "INSERT INTO chat_members \
             (room_id, user_id, role_id, status, invited_by, requested_at) \
             SELECT $1, $2, chat_roles.id, 'invited', $3, $4 FROM chat_roles \
             WHERE chat_roles.room_id = $5 AND chat_roles.name = 'member' \
             ON CONFLICT(room_id, user_id) DO UPDATE SET \
               status = CASE WHEN chat_members.status = 'active' \
                 THEN 'active' ELSE 'invited' END, \
               invited_by = CASE WHEN chat_members.status = 'active' \
                 THEN chat_members.invited_by ELSE excluded.invited_by END, \
               requested_at = CASE WHEN chat_members.status = 'active' \
                 THEN chat_members.requested_at ELSE excluded.requested_at END",
            )
            .bind(room_id)
            .bind(user_id)
            .bind(invited_by)
            .bind(now)
            .bind(room_id)
            .execute(pool)
            .await
            .map(|_| ())
        })?;
        self.chat_membership(room_id, user_id).await
    }

    pub async fn activate_chat_member(
        &self,
        room_id: Uuid,
        user_id: Uuid,
    ) -> Result<Option<ChatMembership>, sqlx::Error> {
        let changed = with_pool!(self, |pool| {
            sqlx::query(
                "UPDATE chat_members SET status = 'active', joined_at = COALESCE(joined_at, $1) \
             WHERE room_id = $2 AND user_id = $3 AND status IN ('pending', 'invited')",
            )
            .bind(Utc::now())
            .bind(room_id)
            .bind(user_id)
            .execute(pool)
            .await
            .map(|result| result.rows_affected())
        })?;
        if changed == 0 {
            return Ok(None);
        }
        // TG-205: an approved request that arrived through an invite link counts as a use.
        self.count_approved_invite_link_join(room_id, user_id)
            .await?;
        self.settle_membership_change(room_id).await?;
        self.chat_membership(room_id, user_id).await
    }

    pub async fn set_chat_member_role(
        &self,
        room_id: Uuid,
        user_id: Uuid,
        role: &str,
    ) -> Result<Option<ChatMembership>, sqlx::Error> {
        let role_exists: bool = with_pool!(self, |pool| {
            sqlx::query_scalar(
                "SELECT EXISTS(SELECT 1 FROM chat_roles \
             WHERE room_id = $1 AND name = $2 AND name IN ('admin', 'member'))",
            )
            .bind(room_id)
            .bind(role)
            .fetch_one(pool)
            .await
        })?;
        if !role_exists {
            return Ok(None);
        }
        let changed = with_pool!(self, |pool| {
            sqlx::query(
                "UPDATE chat_members SET role_id = (\
               SELECT id FROM chat_roles WHERE room_id = $1 AND name = $2\
             ) WHERE room_id = $3 AND user_id = $4 AND status = 'active' \
             AND role_id <> (SELECT id FROM chat_roles WHERE room_id = $5 AND name = 'owner')",
            )
            .bind(room_id)
            .bind(role)
            .bind(room_id)
            .bind(user_id)
            .bind(room_id)
            .execute(pool)
            .await
            .map(|result| result.rows_affected())
        })?;
        if changed == 0 {
            return Ok(None);
        }
        // The legacy role switch appoints with the default rights (the shared `admin` role)
        // or dismisses: either way an explicit selection and a custom title no longer apply.
        self.reset_admin_appointment(room_id, user_id).await?;
        if role == "admin" {
            self.lift_member_restrictions(room_id, user_id).await?;
        }
        self.chat_membership(room_id, user_id).await
    }

    pub async fn delete_chat_membership(
        &self,
        room_id: Uuid,
        user_id: Uuid,
        transfer_owner: bool,
    ) -> Result<Option<ChatMembership>, sqlx::Error> {
        let membership = self.chat_membership(room_id, user_id).await?;
        let Some(membership) = membership else {
            return Ok(None);
        };
        if membership.role == "owner" && !transfer_owner {
            return Ok(None);
        }
        let successor_id = with_pool!(self, |pool| {
            let mut transaction = pool.begin().await?;
            let successor_id = if membership.role == "owner" {
                sqlx::query_scalar(
                    "SELECT memberships.user_id FROM chat_members AS memberships \
                     JOIN chat_roles AS roles ON roles.id = memberships.role_id \
                     WHERE memberships.room_id = $1 AND memberships.user_id <> $2 \
                       AND memberships.status = 'active' \
                     ORDER BY CASE WHEN roles.name = 'admin' THEN 0 ELSE 1 END, \
                       memberships.joined_at, memberships.requested_at, memberships.user_id LIMIT 1",
                )
                .bind(room_id)
                .bind(user_id)
                .fetch_optional(&mut *transaction)
                .await?
            } else {
                None
            };
            if membership.role == "owner" && successor_id.is_none() {
                let is_public: bool = sqlx::query_scalar(
                    "SELECT password_hash = '' FROM chats WHERE id = $1 AND deleted_at IS NULL",
                )
                .bind(room_id)
                .fetch_one(&mut *transaction)
                .await?;
                if !is_public {
                    transaction.rollback().await?;
                    return Ok(None);
                }
                sqlx::query("UPDATE chats SET creator_user_id = NULL WHERE id = $1")
                    .bind(room_id)
                    .execute(&mut *transaction)
                    .await?;
            }
            if let Some(successor_id) = successor_id {
                sqlx::query(
                    "UPDATE chat_members SET role_id = (\
                       SELECT id FROM chat_roles WHERE room_id = $1 AND name = 'owner'\
                     ) WHERE room_id = $2 AND user_id = $3 AND status = 'active'",
                )
                .bind(room_id)
                .bind(room_id)
                .bind(successor_id)
                .execute(&mut *transaction)
                .await?;
                sqlx::query("UPDATE chats SET creator_user_id = $1 WHERE id = $2")
                    .bind(successor_id)
                    .bind(room_id)
                    .execute(&mut *transaction)
                    .await?;
            }
            sqlx::query("DELETE FROM chat_reads WHERE room_id = $1 AND user_id = $2")
                .bind(room_id)
                .bind(user_id)
                .execute(&mut *transaction)
                .await?;
            sqlx::query("DELETE FROM chat_members WHERE room_id = $1 AND user_id = $2")
                .bind(room_id)
                .bind(user_id)
                .execute(&mut *transaction)
                .await?;
            transaction.commit().await?;
            Ok::<_, sqlx::Error>(successor_id)
        })?;
        if membership.role == "owner" {
            if let Some(mut chat) = self.chat(room_id).await {
                chat.creator_user_id = successor_id;
                self.cache_updated_chat(chat).await;
            }
        }
        self.sync_chat_projection(room_id, false).await?;
        Ok(Some(membership))
    }

    pub async fn user_pending_invitations(
        &self,
        user_id: Uuid,
    ) -> Result<Vec<crate::chats::models::PendingGroupInvitation>, sqlx::Error> {
        with_pool!(self, |pool| {
            sqlx::query_as(
                "SELECT m.room_id, c.title AS chat_title, c.avatar_emoji AS chat_avatar, \
                 c.chat_type, m.invited_by AS invited_by_id, inviter.username AS invited_by_username, \
                 inviter.display_name AS invited_by_display_name, m.requested_at \
                 FROM chat_members AS m \
                 JOIN chats AS c ON c.id = m.room_id AND c.deleted_at IS NULL AND c.locked_at IS NULL \
                 LEFT JOIN users AS inviter ON inviter.id = m.invited_by \
                 WHERE m.user_id = $1 AND m.status = 'invited' \
                 ORDER BY m.requested_at DESC",
            )
            .bind(user_id)
            .fetch_all(pool)
            .await
        })
    }

    pub async fn decline_chat_invitation(
        &self,
        room_id: Uuid,
        user_id: Uuid,
    ) -> Result<bool, sqlx::Error> {
        with_pool!(self, |pool| {
            sqlx::query(
                "DELETE FROM chat_members WHERE room_id = $1 AND user_id = $2 AND status = 'invited'",
            )
            .bind(room_id)
            .bind(user_id)
            .execute(pool)
            .await
            .map(|result| result.rows_affected() > 0)
        })
    }
}
