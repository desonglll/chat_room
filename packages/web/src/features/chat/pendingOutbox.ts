/**
 * Tracks in-flight optimistic text messages so:
 * - a message whose TCP connection drops or times out (15s) flips cleanly to `failed`
 *   instead of hanging forever as a zombie `sending` row (which also breaks scroll follow);
 * - the user can 1-click Retry or Dismiss any failed message without losing its text/reply/entities.
 */
import type { ClientFrame, CoreClock, CoreTimerHandle, ReplyExtras } from '@tg/core'
import type { ChatSessionStores } from './chatSessionTypes'

export type MessageClientFrame = ClientFrame

/** TG-409: the reply's quote and source chat, on the wire (only alongside a `reply_to`). */
export function replyExtrasFrame(
  extras: ReplyExtras | undefined,
  replyTo: string,
): { reply_quote?: { text: string; offset: number }; reply_to_chat_id?: string } {
  if (!replyTo || !extras) return {}
  return {
    ...(extras.quote ? { reply_quote: { text: extras.quote.text, offset: extras.quote.offset } } : {}),
    ...(extras.source ? { reply_to_chat_id: extras.source.chatId } : {}),
  }
}

export function applyLockSignal(stores: ChatSessionStores, chatId: string, reason: string): void {
  if (reason !== 'room locked' && reason !== 'system locked') return
  stores.message.getState().clearChat(chatId)
  stores.chatList.getState().setChatLockState(chatId, true, reason === 'system locked' ? 'system' : 'group')
}

const ACK_TIMEOUT_MS = 15_000

interface TrackedSend {
  frame: MessageClientFrame
  timer: CoreTimerHandle | null
}

export interface PendingOutbox {
  /** Record a sent (or failed) frame; starts the 15s ack watchdog when `sent` is true. */
  track(clientMessageId: string, frame: MessageClientFrame, sent: boolean): void
  /** The server acknowledged this message (via echo broadcast): stop timer and forget payload. */
  acknowledge(clientMessageId: string): void
  /** Connection dropped or failed: fail all currently-in-flight messages so user can retry. */
  failInFlight(): void
  /** Retrieve the saved frame for 1-click Retry (restarts watchdog if `sent` is true). */
  takeForRetry(clientMessageId: string): MessageClientFrame | null
  /** User dismissed a failed message: forget payload & clear any timer. */
  discard(clientMessageId: string): void
  /** Session stopping: clear all timers. */
  dispose(): void
}

export function createPendingOutbox(clock: CoreClock, onFailed: (clientMessageId: string) => void): PendingOutbox {
  const entries = new Map<string, TrackedSend>()

  function clearTimer(entry: TrackedSend | undefined) {
    if (entry?.timer !== null && entry?.timer !== undefined) {
      clock.clearTimeout(entry.timer)
      entry.timer = null
    }
  }

  function startWatchdog(clientMessageId: string, entry: TrackedSend) {
    clearTimer(entry)
    entry.timer = clock.setTimeout(() => {
      entry.timer = null
      onFailed(clientMessageId)
    }, ACK_TIMEOUT_MS)
  }

  return {
    track(clientMessageId, frame, sent) {
      const existing = entries.get(clientMessageId)
      clearTimer(existing)
      const entry: TrackedSend = { frame, timer: null }
      entries.set(clientMessageId, entry)
      if (sent) startWatchdog(clientMessageId, entry)
    },
    acknowledge(clientMessageId) {
      const entry = entries.get(clientMessageId)
      if (!entry) return
      clearTimer(entry)
      entries.delete(clientMessageId)
    },
    failInFlight() {
      for (const [id, entry] of entries) {
        if (entry.timer === null) continue
        clearTimer(entry)
        onFailed(id)
      }
    },
    takeForRetry(clientMessageId) {
      const entry = entries.get(clientMessageId)
      if (!entry) return null
      clearTimer(entry)
      return entry.frame
    },
    discard(clientMessageId) {
      const entry = entries.get(clientMessageId)
      clearTimer(entry)
      entries.delete(clientMessageId)
    },
    dispose() {
      for (const entry of entries.values()) clearTimer(entry)
      entries.clear()
    },
  }
}
