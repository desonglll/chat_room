/**
 * The middle pane with a chat open (TG-100 wiring of the M1 features): header (TG-107
 * status, TG-102 back button), the virtual list (TG-101) drawing TG-103 bubbles with every
 * action bound, and TG-104's composer — or the selection bar while messages are selected.
 * `?message=<id>` deep-links into history through the list's jump-to-message.
 */
import { lazy, Suspense, useCallback, useEffect, useMemo, useState, type ReactNode } from 'react'
import { useParams, useSearchParams } from 'react-router-dom'
import {
  authStore,
  chatListStore,
  composerStore,
  messageStore,
  peerReadThrough,
  presenceStore,
  selectChatById,
  selectPresence,
  selectTimeline,
  selectToken,
  uiStore,
} from '@tg/core'
import type { ServerFrame } from '@tg/core'
import { useStore } from 'zustand/react'
import { apiClient } from '../../app/client'
import { copyText } from '../../app/platform'
import { publicOrigin } from '../../app/origin'
import { showToast } from '../../app/toast'
import { t } from '../../i18n/index'
import { useChannelPublisher } from '../channel/useChannelAccess'
import { chatAdminApi } from '../chatAdmin/chatAdminApi'
import { Composer } from '../composer'
import { openMediaViewer } from '../mediaViewer'
import { MessageList } from '../messageList/MessageList'
import type { MessageListApi } from '../messageList/messageListController'
import type { ChatSessionTopicMode } from './chatSession'
import { requestDelete, requestForward, requestReplyElsewhere } from './chatDialogStore'
import { ChatHeader } from './ChatHeader'
import { inChatSearchStore } from './inChatSearchStore'

const GroupLockScreen = lazy(() => import('./GroupLockScreen').then((m) => ({ default: m.GroupLockScreen })))
const InChatSearchBar = lazy(() => import('./InChatSearchBar').then((m) => ({ default: m.InChatSearchBar })))
const ReadReceiptsSheet = lazy(() => import('./ReadReceiptsSheet').then((m) => ({ default: m.ReadReceiptsSheet })))
const ProactiveInsightBanner = lazy(() => import('../aiIntelligence/ProactiveInsightBanner').then((m) => ({ default: m.ProactiveInsightBanner })))
const LiveTypingBanner = lazy(() => import('../presence/LiveTypingBanner').then((m) => ({ default: m.LiveTypingBanner })))
const SelectionBar = lazy(() => import('./SelectionBar').then((m) => ({ default: m.SelectionBar })))
const ChannelFooter = lazy(() => import('../channel/ChannelFooter').then((m) => ({ default: m.ChannelFooter })))
const SlowModeNotice = lazy(() => import('../chatAdmin/slowMode/SlowModeNotice').then((m) => ({ default: m.SlowModeNotice })))
import type { ChatRenderOptions } from './ChatMessage'
import { createChatRenderer } from './ChatMessage'
import { canDeleteAll } from './messageActions'
import { pinMessage } from './pinMessage'
import { PinnedBar } from './pinned/PinnedBar'
import { pinnedStore, refreshPins, selectPins } from './pinned/pinnedStore'
import { unpinMessage } from './pinned/pinnedApi'
import { useChatSession } from './useChatSession'
import { useMessageSelection } from './useMessageSelection'
import { useSlowMode } from '../chatAdmin/slowMode/useSlowMode'
import { useNavigate } from 'react-router-dom'

/** TG-204: one forum topic's view of the chat, assembled by `features/forum`. */
export interface ChatPaneTopic {
  id: string
  mode: ChatSessionTopicMode
  header: ReactNode
  listApi: MessageListApi
  /** Replaces the composer (a closed topic for a non-manager). */
  composerLock?: ReactNode
  /** Every server frame of the chat socket (topic edits refresh the header). */
  onFrame?: ((frame: ServerFrame) => void) | undefined
}

export function ChatPane({ topic }: { topic?: ChatPaneTopic | undefined } = {}) {
  const { chatId = '' } = useParams()
  const [searchParams, setSearchParams] = useSearchParams()
  const chat = useStore(chatListStore, selectChatById(chatId))
  const row = useStore(chatListStore, (state) => state.conversations.find((entry) => entry.room_id === chatId))
  const direct = row?.kind === 'direct'
  const isLocked = Boolean(chat?.is_locked || row?.is_locked)
  const searchOpen = useStore(inChatSearchStore, (state) => state.openChatId === chatId)
  const presence = useStore(presenceStore, selectPresence(chatId))
  const currentUserId = useStore(authStore, (state) => state.session?.user.id ?? '')
  const [readReceiptsMessageId, setReadReceiptsMessageId] = useState<string | null>(null)
  const slowMode = useSlowMode(chatId, currentUserId)
  const navigate = useNavigate()
  const onChatFrame = useCallback(
    (frame: ServerFrame) => {
      topic?.onFrame?.(frame)
      const raw = frame as unknown as { type?: string; insight?: import('../aiIntelligence/aiIntelligenceApi').ChatAiInsight }
      if (raw.type === 'ai_insight' && raw.insight) {
        const ins = raw.insight
        void import('../aiIntelligence/aiIntelligenceApi').then((m) => m.aiInsightStore.getState().pushInsight(chatId, ins))
      }
    },
    [chatId, topic],
  )
  const session = useChatSession(chatId, { topic: topic?.mode ?? null, onFrame: onChatFrame })
  const { connection, sendable, sendFrame, setAtBottom, retryMessage, dismissFailed, reconnect } = session
  const selection = useMessageSelection(chatId)
  const { selected, toggle: toggleSelected, clear: clearSelection } = selection

  useEffect(() => {
    setReadReceiptsMessageId(null)
    uiStore.getState().setActiveChat(chatId)
    return () => uiStore.getState().setActiveChat('')
  }, [chatId])

  useEffect(() => {
    if (!isLocked) return
    messageStore.getState().clearChat(chatId)
    const panel = uiStore.getState().activePanel
    if (panel === 'chatInfo' || panel === 'aiAnalyst') uiStore.getState().closePanel()
  }, [isLocked, chatId])

  const chatType = chat?.chat_type
  const groupIdentity = chatType === 'group' || chatType === 'supergroup'
  const role = chat?.membership_role
  // Server rule (`require_pin_permission`): any member of a private chat, else `message.pin`
  // (owner/admin). A private chat has no `/api/chats` descriptor, hence the sidebar kind.
  const canPin = direct || chatType === 'private' || role === 'owner' || role === 'admin'
  const canDeleteAny = !direct && (role === 'owner' || role === 'admin')
  // Primitive selections: the pane re-renders when the read tick or the delete permission
  // changes, not on every message frame (the list subscribes to the timeline itself).
  const peerReadAt = useStore(messageStore, (state) => peerReadThrough(selectTimeline(chatId)(state), currentUserId))
  const readCursorSignature = useStore(messageStore, (state) => {
    const cursors = selectTimeline(chatId)(state).readCursors
    return Object.entries(cursors)
      .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
      .map(([u, m]) => `${u}:${m}`)
      .join('|')
  })
  const participantIds = useMemo(
    () => presence.participants.map((member) => member.user_id),
    [presence.participants],
  )
  const canViewReadReceipts = chatType !== 'channel'
  // TG-202: in a channel only `message.post` holders get the composer.
  const canPublish = useChannelPublisher(chatAdminApi, chat)
  const selectionMode = selected.size > 0
  const selectionDeletable = useStore(
    messageStore,
    (state) =>
      selectionMode && canDeleteAll(selectTimeline(chatId)(state).messages, selected, currentUserId, canDeleteAny),
  )

  const deps = useMemo<ChatRenderOptions['deps']>(
    () => ({
      chatId,
      viewerId: currentUserId,
      canPin,
      canDeleteAny,
      sendFrame,
      dispatchMode: (target, event) => composerStore.getState().dispatchMode(target, event),
      toggleSelected,
      openMedia: (attachmentId) => openMediaViewer({ chatId, attachmentId }),
      requestDelete: (ids) => void requestDelete(chatId, ids),
      requestForward: (ids) => requestForward(chatId, ids),
      pin: (messageId) =>
        void pinMessage(apiClient, selectToken(authStore.getState()), chatId, messageId)
          .then(() => {
            void refreshPins(chatId)
            showToast(t('w.ux.pinnedToast'), 'success')
          })
          .catch(() => showToast(t('w.ux.actionFailed'), 'error')),
      isPinned: (messageId) => selectPins(chatId)(pinnedStore.getState()).some((pin) => pin.messageId === messageId),
      unpin: (messageId) =>
        void unpinMessage(apiClient, selectToken(authStore.getState()), chatId, messageId)
          .then(() => {
            void refreshPins(chatId)
            showToast(t('w.ux.unpinnedToast'), 'info')
          })
          .catch(() => showToast(t('w.ux.actionFailed'), 'error')),
      ...(canViewReadReceipts ? { viewReadReceipts: (messageId: string) => setReadReceiptsMessageId(messageId) } : {}),
      copy: (text) =>
        void copyText(text).then(
          () => showToast(t('w.ux.copied'), 'success'),
          () => showToast(t('w.ux.actionFailed'), 'error'),
        ),
      copyLink: (messageId) => {
        const url = `${publicOrigin()}/chat/${encodeURIComponent(chatId)}?message=${encodeURIComponent(messageId)}`
        void copyText(url).then(
          () => showToast(t('w.ux.linkCopied'), 'success'),
          () => showToast(t('w.ux.actionFailed'), 'error'),
        )
      },
      retryMessage: (clientMessageId) => {
        if (!retryMessage(clientMessageId)) showToast(t('w.ux.sendFailedToast'), 'error')
      },
      dismissFailed,
      quote: (messageId, content) => {
        // TG-409: the selection must be a slice of this message; a JS string index is the
        // UTF-16 offset the server expects. Without one this is a plain reply.
        const selected = (globalThis.getSelection?.()?.toString() ?? '').trim()
        const offset = selected ? content.indexOf(selected) : -1
        if (offset >= 0) {
          composerStore.getState().setReplyWithExtras(chatId, messageId, { quote: { text: selected, offset } })
        } else {
          composerStore.getState().dispatchMode(chatId, { type: 'reply', messageId })
        }
      },
      replyElsewhere: (source) => requestReplyElsewhere(chatId, source),
      openChatAt: (target, messageId) =>
        void navigate(`/chat/${encodeURIComponent(target)}?message=${encodeURIComponent(messageId)}`),
    }),
    [
      chatId,
      currentUserId,
      canPin,
      canDeleteAny,
      canViewReadReceipts,
      sendFrame,
      toggleSelected,
      navigate,
      retryMessage,
      dismissFailed,
    ],
  )
  const renderMessage = useMemo(
    () =>
      createChatRenderer({
        deps,
        peerReadAt,
        readCursorSignature,
        participantIds,
        selectionMode,
        groupIdentity,
      }),
    [deps, peerReadAt, readCursorSignature, participantIds, selectionMode, groupIdentity],
  )

  // Chronological, like Telegram forwards them — not click order.
  const selectedIds = useCallback(() => {
    const ordered = selectTimeline(chatId)(messageStore.getState()).messages.flatMap((row) =>
      row.type === 'broadcast' && selected.has(row.message_id) ? [row.message_id] : [],
    )
    return ordered.length === selected.size ? ordered : [...selected]
  }, [chatId, selected])

  const selectedText = useCallback(() => {
    return selectTimeline(chatId)(messageStore.getState())
      .messages.flatMap((row) =>
        row.type === 'broadcast' &&
        selected.has(row.message_id) &&
        row.content.trim() !== '' &&
        row.recalled_at === null
          ? [row.content]
          : [],
      )
      .join('\n')
  }, [chatId, selected])

  const clearTargetParam = useCallback(() => {
    setSearchParams(
      (prev) => {
        if (!prev.has('message')) return prev
        const next = new URLSearchParams(prev)
        next.delete('message')
        return next
      },
      { replace: true },
    )
  }, [setSearchParams])

  if (isLocked) {
    return (
      <div className="tg-chat">
        {topic ? topic.header : <ChatHeader chatId={chatId} connection={connection} onReconnect={reconnect} />}
        <Suspense fallback={null}>
          <GroupLockScreen chatId={chatId} chat={chat} row={row} />
        </Suspense>
      </div>
    )
  }

  return (
    <div className="tg-chat">
      {topic ? topic.header : <ChatHeader chatId={chatId} connection={connection} onReconnect={reconnect} />}
      {searchOpen ? (
        <Suspense fallback={null}>
          <InChatSearchBar chatId={chatId} />
        </Suspense>
      ) : null}
      {topic ? null : <PinnedBar chatId={chatId} canUnpin={canPin} />}
      {!topic && <Suspense fallback={null}><ProactiveInsightBanner chatId={chatId} /></Suspense>}
      <MessageList
        key={topic ? `${chatId}:${topic.id}` : chatId}
        chatId={chatId}
        currentUserId={currentUserId}
        renderMessage={renderMessage}
        selectedMessageIds={selected}
        targetMessageId={searchParams.get('message')?.trim() ?? ''}
        onTargetConsumed={clearTargetParam}
        onAtBottomChange={setAtBottom}
        {...(topic ? { api: topic.listApi } : {})}
      />
      {selectionMode ? (
        <Suspense fallback={null}>
          <SelectionBar
            count={selected.size}
            canDelete={selectionDeletable}
            canCopy={selectedText() !== ''}
            onCopy={() => {
              const text = selectedText()
              if (!text) return
              void copyText(text).then(
                () => { showToast(t('w.ux.copied'), 'success'); clearSelection() },
                () => showToast(t('w.ux.actionFailed'), 'error'),
              )
            }}
            onForward={() => { requestForward(chatId, selectedIds()); clearSelection() }}
            onDelete={() => void requestDelete(chatId, selectedIds()).then((ok) => ok && clearSelection())}
            onCancel={clearSelection}
          />
        </Suspense>
      ) : !canPublish ? (
        <Suspense fallback={null}><ChannelFooter chatId={chatId} /></Suspense>
      ) : topic?.composerLock ? (
        topic.composerLock
      ) : (
        <>
          <Suspense fallback={null}><LiveTypingBanner chatId={chatId} /></Suspense>
          {slowMode.wait > 0 && <Suspense fallback={null}><SlowModeNotice wait={slowMode.wait} /></Suspense>}
          <Composer chatId={chatId} currentUserId={currentUserId} members={presence.participants} session={session} canSend={sendable && slowMode.wait === 0} canEdit={sendable} />
        </>
      )}
      {readReceiptsMessageId && (
        <Suspense fallback={null}>
          <ReadReceiptsSheet chatId={chatId} messageId={readReceiptsMessageId} onClose={() => setReadReceiptsMessageId(null)} />
        </Suspense>
      )}
    </div>
  )
}
