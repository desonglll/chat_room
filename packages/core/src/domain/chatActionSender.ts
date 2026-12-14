/**
 * TG-107: the outbound half of chat actions — what the composer / recorder / uploader calls.
 *
 * Telegram's sender contract, adapted to TG-007's frame and our 5 s receiver TTL:
 * - the same action is (re)sent at most once per CHAT_ACTION_RESEND_MS, so a burst of
 *   keystrokes costs one frame per window;
 * - a DIFFERENT action goes out immediately (typing → recording must not wait);
 * - non-`typing` actions are held open by a keep-alive on the injected clock: a user holding
 *   the record button produces no further calls, yet receivers must keep seeing it. `typing`
 *   has no keep-alive — a user who pauses stops calling, and receivers expire the line;
 * - `cancel` sends the stop frame once, only if something was actually announced;
 * - `typing` with an empty preview IS the legacy clear (TG-007 §1: empty content + typing
 *   means stopped), so it is handled as `cancel` rather than sent as a contradiction.
 * The resend window (4 s) sits below TYPING_TTL_MS (5 s) so one late frame does not flicker
 * the receiver's line off and on.
 */
import type { ClientFrame, CoreClock, CoreTimerHandle, TypingAction } from '../types'
import type { ActiveTypingAction } from './typingSummary'

export const CHAT_ACTION_RESEND_MS = 4_000

/** Server cap on the typing preview (`src/realtime/auth.rs::normalize_typing`). */
export const CHAT_ACTION_PREVIEW_CHARS = 512

export type TypingClientFrame = Extract<ClientFrame, { type: 'typing' }>

export interface ChatActionSenderOptions {
  clock: CoreClock
  /** Deliver on the chat's socket; `false` (offline) leaves the action un-announced. */
  send(chatId: string, frame: TypingClientFrame): boolean
  resendIntervalMs?: number
  /** When set, stream live typing text previews with a leading+trailing throttle (e.g. 180 ms). */
  typingPreviewIntervalMs?: number
}

export interface ChatActionSender {
  sendChatAction(chatId: string, action: TypingAction, preview?: string): void
  /** Drops every keep-alive without sending (socket already gone). */
  dispose(): void
}

interface ActiveAction {
  action: ActiveTypingAction
  sentAt: number
  keepAlive: CoreTimerHandle | null
  trailing: CoreTimerHandle | null
  preview: string
  lastSentPreview: string
}

export function createChatActionSender(options: ChatActionSenderOptions): ChatActionSender {
  const { clock } = options
  const interval = options.resendIntervalMs ?? CHAT_ACTION_RESEND_MS
  const liveTypingMs = options.typingPreviewIntervalMs
  const active = new Map<string, ActiveAction>()

  const stopTimers = (entry: ActiveAction) => {
    if (entry.keepAlive !== null) clock.clearTimeout(entry.keepAlive)
    entry.keepAlive = null
    if (entry.trailing !== null) clock.clearTimeout(entry.trailing)
    entry.trailing = null
  }

  const emit = (chatId: string, action: ActiveTypingAction, preview: string): boolean =>
    options.send(chatId, { type: 'typing', content: preview.slice(0, CHAT_ACTION_PREVIEW_CHARS), action })

  const armKeepAlive = (chatId: string, entry: ActiveAction) => {
    if (entry.action === 'typing' && !liveTypingMs) return
    const delay = entry.action === 'typing' ? Math.min(interval, 3_500) : interval
    entry.keepAlive = clock.setTimeout(() => {
      entry.keepAlive = null
      if (active.get(chatId) !== entry) return
      if (!emit(chatId, entry.action, entry.preview)) {
        active.delete(chatId)
        return
      }
      entry.sentAt = clock.now()
      entry.lastSentPreview = entry.preview
      armKeepAlive(chatId, entry)
    }, delay)
  }

  const cancel = (chatId: string) => {
    const entry = active.get(chatId)
    if (!entry) return
    stopTimers(entry)
    active.delete(chatId)
    options.send(chatId, { type: 'typing', content: '', action: 'cancel' })
  }

  return {
    sendChatAction(chatId, action, preview = '') {
      if (action === 'cancel' || (action === 'typing' && !preview)) {
        cancel(chatId)
        return
      }
      const now = clock.now()
      const current = active.get(chatId)
      if (current && current.action === action) {
        if (action === 'typing' && liveTypingMs && preview !== current.lastSentPreview) {
          current.preview = preview
          const elapsed = now - current.sentAt
          if (elapsed >= liveTypingMs) {
            if (current.trailing !== null) {
              clock.clearTimeout(current.trailing)
              current.trailing = null
            }
            if (emit(chatId, action, preview)) {
              current.sentAt = now
              current.lastSentPreview = preview
              if (current.keepAlive !== null) clock.clearTimeout(current.keepAlive)
              armKeepAlive(chatId, current)
            }
          } else if (current.trailing === null) {
            current.trailing = clock.setTimeout(() => {
              current.trailing = null
              if (active.get(chatId) !== current || !current.preview) return
              if (emit(chatId, current.action, current.preview)) {
                current.sentAt = clock.now()
                current.lastSentPreview = current.preview
                if (current.keepAlive !== null) clock.clearTimeout(current.keepAlive)
                armKeepAlive(chatId, current)
              }
            }, liveTypingMs - elapsed)
          }
          return
        }
        if (now - current.sentAt < interval) {
          current.preview = preview
          return
        }
      }
      if (current) stopTimers(current)
      if (!emit(chatId, action, preview)) {
        active.delete(chatId)
        return
      }
      const entry: ActiveAction = {
        action,
        sentAt: now,
        keepAlive: null,
        trailing: null,
        preview,
        lastSentPreview: preview,
      }
      active.set(chatId, entry)
      armKeepAlive(chatId, entry)
    },
    dispose() {
      for (const entry of active.values()) stopTimers(entry)
      active.clear()
    },
  }
}
