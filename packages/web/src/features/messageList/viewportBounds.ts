/**
 * Pure viewport & unread helpers for `MessageList`:
 * - `visibleRowKeys`: locates the actual topmost and bottommost visible `[data-row-key]`
 *   rows inside the scroller rect (unlike Virtuoso's `rangeChanged`, which includes 800px–4900px
 *   of off-screen overscan).
 * - `findFirstUnreadId`: locates the first incoming message strictly after the viewer's read cursor.
 * - `countUnseenIncoming`: counts incoming messages below `seenKey`, falling back to `seenTimeMs`
 *   if the `seenKey` row was deleted so the unread badge never explodes to the whole history.
 */
import type { DisplayMessage } from '@tg/core'
import { messageKey } from '@tg/core'

export interface VisibleRowBounds {
  topKey: string
  bottomKey: string
}

export function visibleRowKeys(scroller: HTMLElement | null): VisibleRowBounds | null {
  if (!scroller) return null
  const box = scroller.getBoundingClientRect()
  if (box.height <= 0) return null
  const rows = scroller.querySelectorAll<HTMLElement>('[data-row-key]')
  let topKey = ''
  let bottomKey = ''
  for (const row of rows) {
    const rect = row.getBoundingClientRect()
    if (rect.bottom <= box.top + 1) continue
    if (rect.top >= box.bottom - 1) break
    const key = row.dataset.rowKey ?? ''
    if (!key) continue
    if (!topKey) topKey = key
    bottomKey = key
  }
  return topKey ? { topKey, bottomKey } : null
}

/** First incoming, non-recalled server message strictly after `readCursorId` ('' if none). */
export function findFirstUnreadId(
  messages: readonly DisplayMessage[],
  readCursorId: string,
  currentUserId: string,
): string {
  if (!readCursorId) return ''
  let cursorIndex = -1
  for (let i = messages.length - 1; i >= 0; i -= 1) {
    const m = messages[i]
    if (m?.type === 'broadcast' && m.message_id === readCursorId) {
      cursorIndex = i
      break
    }
  }
  if (cursorIndex < 0) return ''
  for (let i = cursorIndex + 1; i < messages.length; i += 1) {
    const m = messages[i]
    if (
      m?.type === 'broadcast' &&
      m.sender_id !== currentUserId &&
      !m.recalled_at &&
      !m.message_id.startsWith('pending:')
    ) {
      return m.message_id
    }
  }
  return ''
}

export function messageTimeMs(message: DisplayMessage | undefined): number {
  if (!message || message.type !== 'broadcast') return 0
  const ms = Date.parse(message.timestamp)
  return Number.isFinite(ms) ? ms : 0
}

/** Count unseen incoming messages below `seenKey` (or strictly newer than `seenTimeMs` if `seenKey` was deleted). */
export function countUnseenIncoming(
  messages: readonly DisplayMessage[],
  seenKey: string,
  seenTimeMs: number,
  currentUserId: string,
): number {
  if (!seenKey && seenTimeMs <= 0) return 0
  let unread = 0
  let foundKey = false
  for (let i = messages.length - 1; i >= 0; i -= 1) {
    const m = messages[i] as DisplayMessage
    if (seenKey && messageKey(m) === seenKey) {
      foundKey = true
      break
    }
    if (m.type === 'broadcast' && m.sender_id !== currentUserId && !m.recalled_at) unread += 1
  }
  if (foundKey) return unread
  if (seenTimeMs <= 0) return 0
  let byTime = 0
  for (let i = messages.length - 1; i >= 0; i -= 1) {
    const m = messages[i] as DisplayMessage
    if (m.type !== 'broadcast') continue
    const ms = Date.parse(m.timestamp)
    if (Number.isFinite(ms) && ms <= seenTimeMs) break
    if (m.sender_id !== currentUserId && !m.recalled_at) byTime += 1
  }
  return byTime
}
