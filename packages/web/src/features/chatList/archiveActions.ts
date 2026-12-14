/**
 * Archive / unarchive a chat: optimistic in `chatListStore`, persisted with
 * `PATCH /api/conversations/{id}/preferences`, rolled back if the server refuses. Also the
 * live half of the unarchive-on-new-message rule for the account socket.
 *
 * Framework-free with injected deps, like `chatListController.ts`.
 */
import type { AccountMessageEvent, ApiClient, ChatListStore, ConversationPreferences } from '@tg/core'
import { unarchivesOnMessage, withPreferences } from './archiveRules'

export interface ArchiveDeps {
  client: ApiClient
  token: string
  store: ChatListStore
}

export function updateConversationPreferences(
  client: ApiClient,
  token: string,
  chatId: string,
  body: Partial<Pick<ConversationPreferences, 'is_archived' | 'is_pinned' | 'notification_level' | 'muted_until'>>,
): Promise<ConversationPreferences> {
  return client.json<ConversationPreferences>('PATCH', `/api/conversations/${encodeURIComponent(chatId)}/preferences`, {
    token,
    body,
  })
}

export async function setChatPinned(deps: ArchiveDeps, chatId: string, pinned: boolean): Promise<boolean> {
  const { store } = deps
  const before = store.getState().conversations.find((conversation) => conversation.room_id === chatId)
  if (!before || before.preferences.is_pinned === pinned) return before !== undefined
  store.getState().setConversations(withPreferences(store.getState().conversations, chatId, { is_pinned: pinned }))
  try {
    const saved = await updateConversationPreferences(deps.client, deps.token, chatId, { is_pinned: pinned })
    store.getState().setConversations(withPreferences(store.getState().conversations, chatId, saved))
    return true
  } catch {
    store
      .getState()
      .setConversations(
        withPreferences(store.getState().conversations, chatId, { is_pinned: before.preferences.is_pinned }),
      )
    return false
  }
}

export async function setChatMuted(deps: ArchiveDeps, chatId: string, muted: boolean): Promise<boolean> {
  const { store } = deps
  const before = store.getState().conversations.find((conversation) => conversation.room_id === chatId)
  if (!before) return false
  const nextLevel = muted ? 'none' : 'all'
  const patch: Partial<Pick<ConversationPreferences, 'notification_level' | 'muted_until'>> = muted
    ? { notification_level: nextLevel }
    : { notification_level: nextLevel, muted_until: null }
  store.getState().setConversations(withPreferences(store.getState().conversations, chatId, patch))
  try {
    const saved = await updateConversationPreferences(deps.client, deps.token, chatId, patch)
    store.getState().setConversations(withPreferences(store.getState().conversations, chatId, saved))
    return true
  } catch {
    store.getState().setConversations(
      withPreferences(store.getState().conversations, chatId, {
        notification_level: before.preferences.notification_level,
        muted_until: before.preferences.muted_until,
      }),
    )
    return false
  }
}

/** Resolves true when the server accepted the change; on failure the row returns to where it was. */
export async function setChatArchived(deps: ArchiveDeps, chatId: string, archived: boolean): Promise<boolean> {
  const { store } = deps
  const before = store.getState().conversations.find((conversation) => conversation.room_id === chatId)
  if (!before || before.preferences.is_archived === archived) return before !== undefined
  store.getState().setConversations(withPreferences(store.getState().conversations, chatId, { is_archived: archived }))
  try {
    const saved = await updateConversationPreferences(deps.client, deps.token, chatId, { is_archived: archived })
    store.getState().setConversations(withPreferences(store.getState().conversations, chatId, saved))
    return true
  } catch {
    store
      .getState()
      .setConversations(
        withPreferences(store.getState().conversations, chatId, { is_archived: before.preferences.is_archived }),
      )
    return false
  }
}

export function createChatListRowActions(
  deps: ArchiveDeps,
  notify: (
    message: string,
    tone?: 'info' | 'success' | 'error',
    durationMs?: number,
    action?: { label: string; onClick(): void },
  ) => void,
  copy: {
    failed: string
    archived: string
    unarchived: string
    undo: string
    pinned: string
    unpinned: string
    muted: string
    unmuted: string
  },
) {
  return {
    toggleArchive(chatId: string, archived: boolean) {
      const next = !archived
      void setChatArchived(deps, chatId, next).then((ok) => {
        if (!ok) return notify(copy.failed, 'error')
        notify(next ? copy.archived : copy.unarchived, 'info', 4000, {
          label: copy.undo,
          onClick: () => void setChatArchived(deps, chatId, archived),
        })
      })
    },
    togglePin(chatId: string, pinned: boolean) {
      const next = !pinned
      void setChatPinned(deps, chatId, next).then((ok) => {
        if (!ok) return notify(copy.failed, 'error')
        notify(next ? copy.pinned : copy.unpinned, 'info')
      })
    },
    toggleMute(chatId: string, muted: boolean) {
      const next = !muted
      void setChatMuted(deps, chatId, next).then((ok) => {
        if (!ok) return notify(copy.failed, 'error')
        notify(next ? copy.muted : copy.unmuted, 'info')
      })
    },
  }
}

/**
 * The account socket delivered another member's message: mirror the server trigger so a
 * non-muted archived chat pops back into the main list at once.
 */
export function applyUnarchiveRule(
  store: ChatListStore,
  event: AccountMessageEvent,
  currentUserId: string,
  now: number,
) {
  const conversation = store.getState().conversations.find((candidate) => candidate.room_id === event.room_id)
  if (!conversation || !unarchivesOnMessage(conversation, event.sender_id, currentUserId, now)) return
  store
    .getState()
    .setConversations(withPreferences(store.getState().conversations, event.room_id, { is_archived: false }))
}
