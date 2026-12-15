/**
 * The chat header (TG-100 wiring): mobile back button inline (TG-102), avatar + title,
 * and TG-107's status line (typing / members / last seen) under the title, with the
 * connection-state copy taking its place while the socket is not online.
 */
import { lazy, Suspense, useEffect, useState } from 'react'
import type { ChatSocketStatus } from '@tg/core'
import { chatListStore, presenceStore, selectChatById, selectPresence, uiStore } from '@tg/core'
import { Avatar, IconButton } from '@tg/ui'
import { useStore } from 'zustand/react'
import { ChannelSubtitle } from '../channel/ChannelSubtitle'
import { EmojiStatus } from '../customEmoji/EmojiStatus'
import { ChatHeaderStatus } from '../presence'
import { MobileBackButton } from '../shell/MobileBackButton'
const GroupLockButton = lazy(() => import('./GroupLockScreen').then((m) => ({ default: m.GroupLockButton })))
const RoomPresenceSheet = lazy(() =>
  import('../presence/RoomPresenceSheet').then((m) => ({ default: m.RoomPresenceSheet })),
)
import { inChatSearchStore } from './inChatSearchStore'
import { t } from '../../i18n/index'

function HeaderSearchIcon() {
  return (
    <svg
      width="20"
      height="20"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      aria-hidden="true"
    >
      <circle cx="11" cy="11" r="7" />
      <path d="m20 20-3.5-3.5" />
    </svg>
  )
}

function HeaderInfoIcon() {
  return (
    <svg
      width="20"
      height="20"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      aria-hidden="true"
    >
      <rect x="3" y="4" width="18" height="16" rx="2" />
      <path d="M15 4v16" />
    </svg>
  )
}

function HeaderSparkleIcon() {
  return (
    <svg
      width="20"
      height="20"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.9"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      <path d="M12 3l1.9 5.1L19 10l-5.1 1.9L12 17l-1.9-5.1L5 10l5.1-1.9L12 3z" />
      <path d="M19 15l.9 2.1L22 18l-2.1.9L19 21l-.9-2.1L16 18l2.1-.9L19 15z" />
    </svg>
  )
}

export const CONNECTION_COPY: Partial<Record<ChatSocketStatus, string>> = {
  get connecting() {
    return t('w.chat.9d02d1')
  },
  get offline() {
    return t('w.chat.9cc1b5')
  },
  get failed() {
    return t('w.chat.e0d9b4')
  },
}

/** Telegram: the header toggles the info panel — a second click closes it. */
export function toggleChatInfo(): void {
  const ui = uiStore.getState()
  if (ui.activePanel === 'chatInfo') ui.closePanel()
  else ui.openPanel('chatInfo')
}

function toggleAiAnalyst(): void {
  const ui = uiStore.getState()
  if (ui.activePanel === 'aiAnalyst') ui.closePanel()
  else ui.openPanel('aiAnalyst')
}

export function ChatHeader({
  chatId,
  connection,
  onReconnect,
}: {
  chatId: string
  connection: ChatSocketStatus
  onReconnect?: (() => void) | undefined
}) {
  const chat = useStore(chatListStore, selectChatById(chatId))
  // A private chat has no `/api/chats` descriptor; its sidebar row still names the peer.
  const row = useStore(chatListStore, (state) => state.conversations.find((entry) => entry.room_id === chatId))
  const title = row?.alias || chat?.title || row?.title || '…'
  const emoji = chat?.avatar_emoji || row?.avatar_emoji || undefined
  // TG-1206: a private chat shows the peer's emoji status after the name, as Telegram does.
  const peerId = row?.peer?.id
  const isLocked = Boolean(chat?.is_locked || row?.is_locked)
  const role = chat?.membership_role ?? row?.group?.membership_role
  const isGroup = row?.kind !== 'direct' && chat?.chat_type !== 'private'
  const canEmergencyLock = isGroup && !isLocked && (role === 'owner' || role === 'admin')
  // Debounce transient "connecting" indicator by 700ms so fast handshakes never flash the header.
  const [showConnecting, setShowConnecting] = useState(false)
  useEffect(() => {
    if (connection !== 'connecting') {
      setShowConnecting(false)
      return
    }
    const timer = window.setTimeout(() => setShowConnecting(true), 700)
    return () => window.clearTimeout(timer)
  }, [connection, chatId])
  const effectiveConnection = connection === 'connecting' && !showConnecting ? 'online' : connection
  const connectionCopy = isLocked ? t('w.lock.screenTitle') : CONNECTION_COPY[effectiveConnection]
  const infoOpen = useStore(uiStore, (state) => state.activePanel === 'chatInfo')
  const aiOpen = useStore(uiStore, (state) => state.activePanel === 'aiAnalyst')
  const [presenceOpen, setPresenceOpen] = useState(false)
  const roomPresence = useStore(presenceStore, selectPresence(chatId))
  const peerStatus = useStore(presenceStore, (state) => (peerId ? state.users[peerId] : undefined))
  const peerOnline = Boolean(
    peerId &&
      (peerStatus?.kind === 'online' ||
        roomPresence.statuses[peerId]?.kind === 'online' ||
        roomPresence.members.some((m) => m.user_id === peerId)),
  )
  const onlineCount = new Set([
    ...roomPresence.members.map((m) => m.user_id),
    ...Object.entries(roomPresence.statuses)
      .filter(([, st]) => st.kind === 'online')
      .map(([uid]) => uid),
  ]).size

  useEffect(() => {
    setPresenceOpen(false)
  }, [chatId])

  return (
    <header className="tg-chat__header">
      <MobileBackButton />
      <button
        type="button"
        className="tg-chat__identity"
        onClick={() => toggleChatInfo()}
        aria-label={t('w.chat.49a948')}
        aria-expanded={infoOpen}
      >
        <Avatar label={title} initials={emoji} size={40} online={Boolean(peerId && peerOnline)} />
        <span className="tg-chat__titles">
          <span className="tg-chat__title">
            {title}
            {peerId ? <EmojiStatus userId={peerId} /> : null}
          </span>
          {connectionCopy ? (
            <span className="tg-chat__subtitle tg-chat__subtitle--status" role="status" data-status={connection}>
              {connection === 'connecting' || connection === 'offline' ? (
                <span className="tg-chat__status-dot" aria-hidden="true" />
              ) : null}
              {connectionCopy}
            </span>
          ) : chat?.chat_type === 'channel' ? (
            <ChannelSubtitle chatId={chatId} className="tg-chat__subtitle" />
          ) : (
            <ChatHeaderStatus chatId={chatId} className="tg-chat__subtitle" />
          )}
        </span>
      </button>
      <div className="tg-chat__actions">
        {!isLocked && (connection === 'failed' || connection === 'offline') && onReconnect ? (
          <button type="button" className="tg-chat__reconnect-btn" onClick={onReconnect}>
            {t('w.ux.reconnect')}
          </button>
        ) : null}
        {!isLocked ? (
          <button
            type="button"
            className="tg-presence-trigger"
            onClick={() => setPresenceOpen(true)}
            aria-label="查看实时在线与活跃时间"
            title="查看实时在线成员、上线与活跃时间"
          >
            <span
              className={
                (peerId ? peerOnline : onlineCount > 0)
                  ? 'tg-presence-trigger__dot'
                  : 'tg-presence-trigger__dot tg-presence-trigger__dot--offline'
              }
              aria-hidden="true"
            />
            <span>{peerId ? (peerOnline ? '在线' : '离线') : `${onlineCount} 在线`}</span>
          </button>
        ) : null}
        {!isLocked ? (
          <IconButton
            label="AI 会话分析与问答"
            variant="plain"
            aria-pressed={aiOpen}
            style={aiOpen ? { color: 'var(--tg-accent)', background: 'var(--tg-accent-soft)' } : undefined}
            onClick={toggleAiAnalyst}
          >
            <HeaderSparkleIcon />
          </IconButton>
        ) : null}
        {!isLocked ? (
          <IconButton
            label={t('w.ux.searchInChat')}
            variant="plain"
            onClick={() => {
              const store = inChatSearchStore.getState()
              if (store.openChatId === chatId) store.close()
              else store.open(chatId)
            }}
          >
            <HeaderSearchIcon />
          </IconButton>
        ) : null}
        {canEmergencyLock ? (
          <Suspense fallback={null}>
            <GroupLockButton chatId={chatId} variant="icon" />
          </Suspense>
        ) : null}
        <IconButton label={t('w.ux.toggleInfo')} variant="plain" onClick={() => toggleChatInfo()}>
          <HeaderInfoIcon />
        </IconButton>
      </div>
      {presenceOpen ? (
        <Suspense fallback={null}>
          <RoomPresenceSheet chatId={chatId} onClose={() => setPresenceOpen(false)} />
        </Suspense>
      ) : null}
    </header>
  )
}
