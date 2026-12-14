/**
 * Mirrors of the canonical chat contract (`/api/chats/*`, TG-004 devlog §5).
 *
 * The display title is `title` (TG-602 removed the old `name` duplicate everywhere). The server never
 * serialises `password_hash` or `access_hash`, so they do not exist here at all.
 */

/** The four conversation shapes. `src/chats/chat_type.rs` — lowercase on the wire. */
export type ChatType = 'private' | 'group' | 'supergroup' | 'channel'

export type JoinPolicy = 'open' | 'approval'

export type MembershipStatus = 'pending' | 'invited' | 'active' | 'banned'

export type MembershipRole = 'owner' | 'admin' | 'member'

/**
 * The chat descriptor as `GET /api/chats/:id` serialises `src/chats/models.rs::Chat`.
 *
 * `membership_status` / `membership_role` are OMITTED (not null) when the requester has no
 * membership row — `skip_serializing_if = "Option::is_none"` on the Rust side — hence
 * optional-and-absent rather than nullable here.
 */
export interface Chat {
  id: string
  chat_type: ChatType
  title: string
  has_password: boolean
  creator_user_id: string | null
  join_policy: JoinPolicy
  avatar_emoji: string
  description: string
  /** Public `@handle`; only a supergroup or channel may hold one. */
  username: string | null
  is_forum: boolean
  /** A channel's discussion group. */
  linked_chat_id: string | null
  slow_mode_seconds: number
  auto_delete_seconds: number
  signatures_enabled: boolean
  history_visible_to_new_members: boolean
  /** Projection maintained by membership transactions; authoritative count stays in SQL. */
  member_count: number
  membership_status?: MembershipStatus
  membership_role?: MembershipRole
  unread_count: number
  is_locked?: boolean
  locked_at?: string | null
  locked_by?: string | null
  lock_scope?: 'group' | 'system' | string | null
  created_at: string
}

export interface GroupLockStatus {
  room_id: string
  locked: boolean
  locked_at: string | null
  locked_by: string | null
  lock_scope: 'group' | 'system' | string | null
  can_lock: boolean
  can_unlock: boolean
}

export interface PendingGroupInvitation {
  room_id: string
  chat_title: string
  chat_avatar: string
  chat_type: string
  invited_by_id: string | null
  invited_by_username: string | null
  invited_by_display_name: string | null
  requested_at: string
}

/** One member row as WS `presence` / `auth_ok` carry it (TG-007 left it unchanged). */
export interface ChatMember {
  user_id: string
  username: string
  avatar_emoji: string
  connected_at?: string | null
  last_active_at?: string | null
}

/** REST membership row (`/api/chats/:id/members`), also the WS `member_updated` payload. */
export interface ChatMembership {
  user_id: string
  username: string
  avatar_emoji: string
  nickname: string
  role: MembershipRole
  status: MembershipStatus
  requested_at: string
  joined_at: string | null
}

export interface CreateChatRequest {
  title: string
  password: string | null
  join_policy: JoinPolicy
  avatar_emoji?: string
  description?: string
  /** TG-202: `'group'` (default) or `'channel'`; any other type is refused. */
  chat_type?: 'group' | 'channel'
  /** TG-202: a channel's author signatures; ignored for a group. */
  signatures_enabled?: boolean
  /** Optional initial member usernames to add immediately on group creation. */
  member_usernames?: string[]
}

export interface UpdateChatRequest {
  title?: string
  current_password?: string
  new_password?: string
  join_policy?: JoinPolicy
  avatar_emoji?: string
  description?: string
}
