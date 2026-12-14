/**
 * The account socket (`/ws/account`) → `chatListStore`: other members' new messages in
 * every chat, and the unread snapshot. Framework-free with an injected socket factory
 * and clock, so reconnect behaviour is testable with fakes.
 *
 * The server never echoes the caller's own messages here; `timelineMirror.ts` covers
 * those from the open chat's timeline.
 */
import type { AccountChatState, AccountMessageEvent, ChatListStore, CoreClock, CoreSocketFactory } from '@tg/core'
import { reconnectDelayMs } from '@tg/core'
import { applyUnarchiveRule } from './archiveActions'

export interface AccountFeedOptions {
  url: string
  token: string
  socketFactory: CoreSocketFactory
  clock: CoreClock
  store: ChatListStore
  activeChatId: () => string
  /** The signed-in user; own messages never unarchive (the socket skips them anyway). */
  currentUserId?: (() => string) | undefined
  /** Reload the list: after a reconnect (missed events) and when an unknown chat appears. */
  resync: () => void
  /** TG-703: every other frame (`notifications_changed`, `social_changed`, …). */
  onSignal?: ((frame: { type: string } & Record<string, unknown>) => void) | undefined
  /** OP-203: called on every incoming `new_message` frame for browser alerts. */
  onMessage?: ((event: AccountMessageEvent) => void) | undefined
}

type AccountFrame = AccountMessageEvent | { type: 'unread_counts'; chats: AccountChatState[] } | { type: string }

function parseFrame(data: string): AccountFrame | null {
  try {
    const parsed = JSON.parse(data) as AccountFrame | null
    return typeof parsed === 'object' && parsed !== null && typeof parsed.type === 'string' ? parsed : null
  } catch {
    return null
  }
}

/** Starts the feed; the returned function stops it for good. */
export function startAccountFeed(options: AccountFeedOptions): () => void {
  let stopped = false
  let attempt = 0
  let timer: unknown = null
  let socket: ReturnType<CoreSocketFactory> | null = null

  const handle = (frame: AccountFrame) => {
    const state = options.store.getState()
    if (frame.type === 'new_message') {
      const event = frame as AccountMessageEvent
      if (!state.conversations.some((conversation) => conversation.room_id === event.room_id)) options.resync()
      else {
        state.applyAccountMessage(event, options.activeChatId())
        applyUnarchiveRule(options.store, event, options.currentUserId?.() ?? '', options.clock.now())
      }
      options.onMessage?.(event)
    } else if (frame.type === 'unread_counts') {
      const chats = (frame as { chats: AccountChatState[] }).chats
      const known = new Set(state.conversations.map((conversation) => conversation.room_id))
      const unknown = chats.some((entry) => entry.membership_status === 'active' && !known.has(entry.room_id))
      state.applyUnreadCounts(chats)
      if (unknown) options.resync()
    } else {
      options.onSignal?.(frame as { type: string } & Record<string, unknown>)
    }
  }

  const scheduleReconnect = () => {
    if (stopped || timer !== null) return
    timer = options.clock.setTimeout(() => {
      timer = null
      connect()
    }, reconnectDelayMs(attempt))
    attempt += 1
  }

  const connect = () => {
    if (stopped) return
    let current: ReturnType<CoreSocketFactory>
    try {
      current = options.socketFactory(options.url)
    } catch {
      scheduleReconnect()
      return
    }
    socket = current
    current.onopen = () => {
      current.send(JSON.stringify({ token: options.token }))
      if (attempt > 0) options.resync()
      attempt = 0
    }
    current.onmessage = (data) => {
      const frame = parseFrame(data)
      if (frame) handle(frame)
    }
    current.onclose = () => {
      if (stopped || socket !== current) return
      socket = null
      scheduleReconnect()
    }
    current.onerror = null
  }

  const wakeReconnect = () => {
    if (stopped || socket !== null) return
    if (timer !== null) {
      options.clock.clearTimeout(timer)
      timer = null
    }
    attempt = 0
    connect()
  }

  const forceReconnect = () => {
    if (stopped) return
    if (timer !== null) {
      options.clock.clearTimeout(timer)
      timer = null
    }
    const stale = socket
    socket = null
    stale?.close(1000, 'resume reconnect')
    attempt = 0
    connect()
    options.resync()
  }

  const hasWindow = typeof window !== 'undefined' && typeof window.addEventListener === 'function'
  const hasDocument = typeof document !== 'undefined' && typeof document.addEventListener === 'function'
  const onVisible = () => {
    if (!hasDocument || document.visibilityState === 'visible') wakeReconnect()
  }
  if (hasWindow) {
    window.addEventListener('online', wakeReconnect)
    window.addEventListener('tg:native-resume', forceReconnect)
  }
  if (hasDocument) document.addEventListener('visibilitychange', onVisible)

  connect()
  return () => {
    stopped = true
    if (hasWindow) {
      window.removeEventListener('online', wakeReconnect)
      window.removeEventListener('tg:native-resume', forceReconnect)
    }
    if (hasDocument) document.removeEventListener('visibilitychange', onVisible)
    if (timer !== null) options.clock.clearTimeout(timer)
    socket?.close(1000, 'client closed')
    socket = null
  }
}
