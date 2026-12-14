/**
 * Per-chat scroll anchor memory: switching Chat A → Chat B → Chat A restores where the
 * reader left off instead of always dumping at the bottom (cleared on sign-out).
 */
import { registerSignOutCleanup } from '../../app/session'
import type { ReturnAnchor } from './messageListState'

const MAX_REMEMBERED_CHATS = 60
const anchors = new Map<string, ReturnAnchor>()

export function saveScrollAnchor(chatId: string, anchor: ReturnAnchor): void {
  if (!chatId || !anchor.key) return
  if (anchors.has(chatId)) anchors.delete(chatId)
  anchors.set(chatId, anchor)
  if (anchors.size > MAX_REMEMBERED_CHATS) {
    const oldest = anchors.keys().next().value
    if (oldest !== undefined) anchors.delete(oldest)
  }
}

export function loadScrollAnchor(chatId: string): ReturnAnchor | null {
  return anchors.get(chatId) ?? null
}

export function clearScrollAnchor(chatId: string): void {
  anchors.delete(chatId)
}

export function clearAllScrollAnchors(): void {
  anchors.clear()
}

registerSignOutCleanup(clearAllScrollAnchors)
