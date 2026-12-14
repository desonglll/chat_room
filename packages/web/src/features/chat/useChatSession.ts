/**
 * React lifecycle around `createChatSession`: one session per (chat, session token)
 * effect run — StrictMode's double-mount simply builds a second session after cleanly
 * stopping the first (store merges are idempotent, so the replay is harmless).
 */
import { useCallback, useEffect, useRef, useState } from 'react'
import type { ChatSocketStatus, ClientFrame, ServerFrame } from '@tg/core'
import { authStore, chatListStore, composerStore, messageStore, presenceStore, selectToken } from '@tg/core'
import { useStore } from 'zustand/react'
import { apiClient, draftsApi } from '../../app/client'
import {
  browserClock,
  browserStorage,
  chatSocketUrl,
  createBrowserSocket,
  onPageActive,
  pageActive,
} from '../../app/platform'
import { registerSignOutCleanup } from '../../app/session'
import type { ChatSession, ChatSessionTopicMode, SendMessageOptions } from './chatSession'
import { createChatSession } from './chatSession'
import { registerChatSession } from './chatSessionRegistry'
import { pollStore } from '../poll/pollStore'
import { channelStore } from '../channel/channelStore'

const DRAFT_KEY_PREFIX = 'tg.draft.v1.'
const localDraftKey = (chatId: string) => `${DRAFT_KEY_PREFIX}${chatId}`

registerSignOutCleanup(() => {
  try {
    for (let i = window.localStorage.length - 1; i >= 0; i -= 1) {
      const key = window.localStorage.key(i)
      if (key?.startsWith(DRAFT_KEY_PREFIX)) window.localStorage.removeItem(key)
    }
  } catch {
    // Ignore restricted storage environments.
  }
})

export interface ChatSessionHandle {
  connection: ChatSocketStatus
  /** TG-1208: the composer's gate — true while opening (sends are parked) and when online. */
  sendable: boolean
  sendMessage(text: string, options?: SendMessageOptions): boolean
  setDraftText(text: string): void
  sendFrame(frame: ClientFrame): boolean
  setAtBottom(atBottom: boolean): void
  markRead(): void
  retryMessage(clientMessageId: string): boolean
  dismissFailed(clientMessageId: string): void
  reconnect(): void
}

/** TG-204: forum modes. `topic` must be memoized — a new object restarts the session. */
export interface ChatSessionHookOptions {
  topic?: ChatSessionTopicMode | null | undefined
  /** False: no chat-level `read` frame (the forum topic list). */
  readCursor?: boolean | undefined
  /** Every server frame; the latest callback is used without restarting the session. */
  onFrame?: ((frame: ServerFrame) => void) | undefined
}

export function useChatSession(chatId: string, hookOptions: ChatSessionHookOptions = {}): ChatSessionHandle {
  const { topic = null, readCursor = true } = hookOptions
  const onFrameRef = useRef(hookOptions.onFrame)
  useEffect(() => {
    onFrameRef.current = hookOptions.onFrame
  })
  const token = useStore(authStore, selectToken)
  const currentUserId = useStore(authStore, (state) => state.session?.user.id ?? '')
  const sessionRef = useRef<ChatSession | null>(null)
  const atBottomRef = useRef(true)
  const [connection, setConnection] = useState<ChatSocketStatus>('idle')
  const [sendable, setSendable] = useState(false)

  useEffect(() => {
    if (!chatId || !token || !currentUserId) return
    atBottomRef.current = true
    // Restore any locally cached unsent draft that hadn't finished debounced cloud PUT before reload.
    const cachedDraft = browserStorage.getItem(localDraftKey(chatId))
    if (cachedDraft && !composerStore.getState().drafts[chatId]?.text) {
      composerStore.getState().setDraftText(chatId, cachedDraft)
    }
    const session = createChatSession({
      chatId,
      token,
      currentUserId,
      socketUrl: chatSocketUrl(chatId),
      createSocket: createBrowserSocket,
      clock: browserClock,
      client: apiClient,
      draftsApi,
      isVisible: pageActive,
      isAtBottom: () => atBottomRef.current,
      topic,
      readCursor,
      stores: {
        message: messageStore,
        presence: presenceStore,
        composer: composerStore,
        chatList: chatListStore,
        poll: pollStore,
        channel: channelStore,
      },
    })
    sessionRef.current = session
    const offStatus = session.onStatus(setConnection)
    const offSendable = session.onSendable(setSendable)
    const offFrame = session.onFrame((frame) => onFrameRef.current?.(frame))
    const unregister = registerChatSession(chatId, session)
    const offActive = onPageActive(() => session.markRead())
    const flushOnHide = () => {
      if (document.visibilityState === 'hidden') session.flushDraft()
    }
    const flushOnUnload = () => session.flushDraft()
    const onNativeResume = () => session.reconnect()
    document.addEventListener('visibilitychange', flushOnHide)
    window.addEventListener('pagehide', flushOnUnload)
    window.addEventListener('tg:native-resume', onNativeResume)
    if ('Capacitor' in window) {
      void import('../../app/native/echoNative').then(({ clearNativeChatNotifications }) =>
        clearNativeChatNotifications(`chat:${chatId}`),
      )
    }
    session.start()
    setConnection(session.status())
    setSendable(session.sendable())
    return () => {
      offStatus()
      offSendable()
      offFrame()
      offActive()
      document.removeEventListener('visibilitychange', flushOnHide)
      window.removeEventListener('pagehide', flushOnUnload)
      window.removeEventListener('tg:native-resume', onNativeResume)
      unregister()
      session.stop()
      sessionRef.current = null
    }
  }, [chatId, token, currentUserId, topic, readCursor])

  const sendMessage = useCallback(
    (text: string, options?: SendMessageOptions) => {
      const sent = sessionRef.current?.sendMessage(text, options) ?? false
      if (sent && chatId) browserStorage.removeItem(localDraftKey(chatId))
      return sent
    },
    [chatId],
  )
  const setDraftText = useCallback(
    (text: string) => {
      if (chatId) {
        if (text) browserStorage.setItem(localDraftKey(chatId), text)
        else browserStorage.removeItem(localDraftKey(chatId))
      }
      sessionRef.current?.setDraftText(text)
    },
    [chatId],
  )

  const sendFrame = useCallback((frame: ClientFrame) => sessionRef.current?.sendFrame(frame) ?? false, [])
  const setAtBottom = useCallback((value: boolean) => {
    const prev = atBottomRef.current
    atBottomRef.current = value
    if (value && !prev) sessionRef.current?.markRead()
  }, [])
  const markRead = useCallback(() => sessionRef.current?.markRead(), [])
  const retryMessage = useCallback(
    (clientMessageId: string) => sessionRef.current?.retryMessage(clientMessageId) ?? false,
    [],
  )
  const dismissFailed = useCallback((clientMessageId: string) => {
    sessionRef.current?.dismissFailed(clientMessageId)
  }, [])
  const reconnect = useCallback(() => sessionRef.current?.reconnect(), [])

  return {
    connection,
    sendable,
    sendMessage,
    setDraftText,
    sendFrame,
    setAtBottom,
    markRead,
    retryMessage,
    dismissFailed,
    reconnect,
  }
}
