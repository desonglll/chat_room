import { refreshPins } from './pinned/pinnedStore'
import type { ChatDraft, CoreTimerHandle, ServerFrame } from '@tg/core'
import { EMPTY_DRAFT, TYPING_TTL_MS, classifyMessageMotion, createChatSocket, createDraftSynchronizer, createRandomUuid, getChat, listChatMessages, storedMessageToBroadcast } from '@tg/core'
import { applyPollFrame } from '../poll/pollStore'
import { applyViewsFrame } from '../channel/channelStore'
import { applyLocationFrame } from '../location/liveLocationStore'
import { applyLinkPreviewFrame } from '../linkPreview/linkPreviewStore'
import { applyVoiceListenedFrame } from '../voice/voiceStore'
import type { ChatSession, ChatSessionOptions } from './chatSessionTypes'
import { createOpeningSendQueue } from './openingSendQueue'
import { applyLockSignal, createPendingOutbox, replyExtrasFrame } from './pendingOutbox'
import { MAX_MESSAGE_CHARS } from './chatSessionTypes'

export type { ChatSession, ChatSessionOptions, ChatSessionStores, ChatSessionTopicMode, SendMessageOptions } from './chatSessionTypes'
export { MAX_MESSAGE_CHARS } from './chatSessionTypes'

export function createChatSession(options: ChatSessionOptions): ChatSession {
  const { chatId, currentUserId, clock, stores } = options
  const topic = options.topic ?? null
  let stopped = false
  const unsubscribers: Array<() => void> = []
  let expiryTimer: CoreTimerHandle | null = null
  let lastReadSent = ''
  let knownParticipants = -1
  let serverDraftMayExist = false
  let sendEpoch = 0
  let replayingHistory = false
  let replayBuffer: Array<Extract<ServerFrame, { type: 'broadcast' }>> = []
  const openingSends = createOpeningSendQueue()
  const outbox = createPendingOutbox(clock, (clientMessageId) =>
    stores.message.getState().markDelivery(chatId, clientMessageId, 'failed'),
  )
  const sendableHandlers = new Set<(sendable: boolean) => void>()

  const socket = createChatSocket({
    url: options.socketUrl,
    token: options.token,
    createSocket: options.createSocket,
    clock,
    fetchMissed: async () => {
      const page = topic
        ? await topic.latest()
        : await listChatMessages(options.client, chatId, { token: options.token })
      return page.slice().reverse()
    },
  })

  const synchronizer = createDraftSynchronizer(
    async (id, draft) => {
      const epoch = sendEpoch
      if (draft.text !== '' || draft.reply_to_message_id !== null) serverDraftMayExist = true
      const stored = await options.draftsApi.put(id, draft)
      if (epoch === sendEpoch) acceptRemoteDraft(stored)
    },
    { clock },
  )

  function acceptRemoteDraft(draft: ChatDraft): void {
    serverDraftMayExist = draft.text !== '' || draft.reply_to_message_id !== null
    synchronizer.accept(chatId, {
      text: draft.text,
      reply_to_message_id: draft.reply_to_message_id,
      topic_id: draft.topic_id,
    })
    if (synchronizer.pending(chatId)) return
    stores.composer.getState().applyDraftUpdated(chatId, { ...draft, type: 'draft_updated' })
  }

  function scheduleTypingExpiry(): void {
    if (expiryTimer !== null) clock.clearTimeout(expiryTimer)
    expiryTimer = clock.setTimeout(() => {
      expiryTimer = null
      stores.presence.getState().expireTyping(chatId, clock.now())
      if (stores.presence.getState().chats[chatId]?.typing.length) scheduleTypingExpiry()
    }, TYPING_TTL_MS + 50)
  }

  function refreshDescriptor(participants: number): void {
    if (participants === knownParticipants) return
    const first = knownParticipants < 0
    knownParticipants = participants
    const known = stores.chatList.getState().chats.find((chat) => chat.id === chatId)
    if (first && known?.member_count === participants) return
    getChat(options.client, chatId, options.token)
      .then((chat) => {
        if (chat) stores.chatList.getState().upsertChat(chat)
      })
      .catch(() => undefined)
  }

  /** TG-1208: whether the composer may send now — parked while opening, live once ready. */
  function sendable(): boolean {
    if (stopped) return false
    if (openingSends.opening()) return socket.status() !== 'failed'
    return socket.status() === 'online'
  }

  function notifySendable(): void {
    const value = sendable()
    for (const handler of [...sendableHandlers]) handler(value)
  }

  function failParked(): void {
    openingSends.abandon((clientMessageId) => stores.message.getState().markDelivery(chatId, clientMessageId, 'failed'))
  }

  function markRead(): void {
    if (options.readCursor === false) return
    if (socket.status() !== 'online' || !(options.isVisible?.() ?? true) || !(options.isAtBottom?.() ?? true)) return
    const timeline = stores.message.getState().timelines[chatId]
    if (!timeline?.historyReady) return
    let newest = ''
    for (let index = timeline.messages.length - 1; index >= 0; index -= 1) {
      const message = timeline.messages[index]
      if (message?.type !== 'broadcast' || message.message_id.startsWith('pending:')) continue
      newest = message.message_id
      break
    }
    if (!newest || newest === lastReadSent || newest === timeline.readCursors[currentUserId]) return
    lastReadSent = newest
    if (topic) topic.read(newest)
    else socket.send({ type: 'read', message_id: newest })
  }

  return {
    start() {
      unsubscribers.push(
        socket.on('auth_ok', (frame) => {
          replayingHistory = true
          replayBuffer = []
          stores.presence.getState().applyAuthOk(chatId, frame)
          stores.message.getState().applyReadReceipts(chatId, frame.read_receipts)
          refreshDescriptor(frame.participants.length)
        }),
        socket.on('history_complete', () => {
          replayingHistory = false
          if (replayBuffer.length > 0) {
            const batch = replayBuffer
            replayBuffer = []
            const acks = stores.message.getState().applyBroadcastBatch(chatId, batch, 'none')
            for (const ack of acks) outbox.acknowledge(ack)
          }
          const ready = () => {
            if (stopped) return
            stores.message.getState().setHistoryReady(chatId, true)
            // TG-1208: the sends made while opening go out now, after the replay, in order.
            openingSends.ready(({ clientMessageId, frame }) => {
              const ok = socket.send(frame)
              outbox.track(clientMessageId, frame, ok)
              if (!ok) stores.message.getState().markDelivery(chatId, clientMessageId, 'failed')
            })
            notifySendable()
            markRead()
          }
          if (!topic) return ready()
          // The chat-wide replay may hold none of a quiet topic's messages: merge the
          // topic's newest page (older than the replay, deduped by id) before opening.
          topic
            .latest()
            .then((page) => {
              if (!stopped) stores.message.getState().prependHistory(chatId, page.map(storedMessageToBroadcast))
            })
            .catch(() => {
              // The replayed rows still open; older pages load on scroll.
            })
            .finally(ready)
        }),
        socket.on('broadcast', (frame) => {
          if (topic && !topic.accepts(frame)) return
          if (replayingHistory) {
            replayBuffer.push(frame)
            return
          }
          const ready = stores.message.getState().timelines[chatId]?.historyReady ?? false
          const motion = classifyMessageMotion(ready, frame.sender_id, currentUserId)
          const ack = stores.message.getState().applyBroadcast(chatId, frame, motion)
          if (ack) outbox.acknowledge(ack)
          if (ready && frame.sender_id !== currentUserId) markRead()
        }),
        socket.on('read_receipt', (frame) => stores.message.getState().applyReadReceipts(chatId, [frame])),
        socket.on('presence', (frame) => {
          stores.presence.getState().applyPresence(chatId, frame)
          refreshDescriptor(frame.participants.length)
        }),
        socket.on('typing', (frame) => {
          stores.presence.getState().applyTyping(chatId, frame, clock.now())
          scheduleTypingExpiry()
        }),
        socket.on('user_status', (frame) => stores.presence.getState().applyUserStatus(chatId, frame)),
        socket.on('message_edited', (frame) => stores.message.getState().applyEdit(chatId, frame)),
        socket.on('message_recalled', (frame) => stores.message.getState().applyRecall(chatId, frame)),
        socket.on('messages_deleted', (frame) => stores.message.getState().applyDeleted(chatId, frame)),
        socket.on('reaction_changed', (frame) => stores.message.getState().applyReaction(chatId, frame)),
        socket.on('chat_updated', (frame) => stores.chatList.getState().applyChatUpdated(frame.chat)),
        socket.on('draft_updated', (frame) => acceptRemoteDraft(frame)),
        socket.on('poll_updated', (frame) => {
          if (stores.poll) applyPollFrame(frame, stores.poll)
        }),
        socket.on('message_views_updated', (frame) => {
          if (stores.channel) applyViewsFrame(frame, stores.channel)
        }),
        // TG-408: link cards built after delivery (features/linkPreview).
        socket.on('link_preview_updated', (frame) => applyLinkPreviewFrame(frame)),
        // TG-407: live location points (features/location).
        socket.on('location_updated', (frame) => applyLocationFrame(frame)),
        // TG-401: the listener's and the sender's unlistened dots (features/voice).
        socket.on('voice_listened', (frame) => applyVoiceListenedFrame(frame)),
        // TG-901: someone pinned or unpinned here; the bar re-reads the pins.
        socket.on('pins_changed', () => void refreshPins(chatId)),
        socket.on('auth_fail', (frame) => applyLockSignal(stores, chatId, frame.reason)),
        socket.on('system', (frame) => applyLockSignal(stores, chatId, frame.content)),
        socket.onStatus((status) => {
          if (status === 'failed') failParked()
          if (status === 'offline' || status === 'failed') outbox.failInFlight()
          notifySendable()
        }),
      )
      socket.connect()
      const initialEpoch = sendEpoch
      options.draftsApi
        .get(chatId)
        .then((stored) => {
          if (stored && !stopped && initialEpoch === sendEpoch) acceptRemoteDraft(stored)
        })
        .catch(() => undefined)
    },

    stop() {
      stopped = true
      failParked()
      outbox.dispose()
      sendableHandlers.clear()
      synchronizer.flush(chatId)
      synchronizer.dispose()
      if (socket.status() === 'online') socket.send({ type: 'typing', content: '', action: 'cancel' })
      for (const unsubscribe of unsubscribers) unsubscribe()
      unsubscribers.length = 0
      if (expiryTimer !== null) {
        clock.clearTimeout(expiryTimer)
        expiryTimer = null
      }
      socket.close()
      // Keep the LRU-cached timeline warm in messageStore so re-entering a chat
      // renders on frame 0 without a blank spinner flash. Only clear on lock/logout.
      stores.message.getState().setHistoryReady(chatId, false)
    },

    sendMessage(text, options) {
      const content = text.trim()
      if (!content || [...content].length > MAX_MESSAGE_CHARS) return false
      const clientMessageId = createRandomUuid()
      const draft = stores.composer.getState().drafts[chatId] ?? EMPTY_DRAFT
      const replyTo = draft.replyToMessageId ?? ''
      const entities = options?.entities ?? []
      stores.message.getState().appendOptimistic(chatId, {
        clientMessageId,
        content,
        replyTo,
        currentUserId,
        participants: stores.presence.getState().chats[chatId]?.participants ?? [],
        ...(entities.length ? { entities } : {}),
      })
      const frame = {
        type: 'message' as const,
        content,
        ...(replyTo ? { reply_to: replyTo } : {}),
        ...replyExtrasFrame(stores.composer.getState().replyExtras[chatId], replyTo),
        client_message_id: clientMessageId,
        ...(topic?.sendTopicId ? { topic_id: topic.sendTopicId } : {}),
        ...(options?.silent ? { silent: true } : {}),
        ...(options?.noLinkPreview ? { no_link_preview: true } : {}),
        ...(entities.length ? { entities } : {}),
      }
      // TG-1208: while the chat is still opening the send is parked, not refused.
      sendEpoch += 1
      const parked = openingSends.opening() && sendable()
      if (parked) openingSends.push(clientMessageId, frame)
      const sent = parked || socket.send(frame)
      outbox.track(clientMessageId, frame, !parked && sent)
      if (!sent) stores.message.getState().markDelivery(chatId, clientMessageId, 'failed')
      stores.composer.getState().clearDraft(chatId)
      if (serverDraftMayExist) {
        synchronizer.update(chatId, { text: '' })
        synchronizer.flush(chatId)
      } else {
        synchronizer.dispose()
      }
      return sent
    },

    retryMessage(clientMessageId) {
      const frame = outbox.takeForRetry(clientMessageId)
      if (!frame) return false
      stores.message.getState().markDelivery(chatId, clientMessageId, 'sending')
      const parked = openingSends.opening() && sendable()
      if (parked) openingSends.push(clientMessageId, frame)
      const sent = parked || socket.send(frame)
      outbox.track(clientMessageId, frame, !parked && sent)
      if (!sent) stores.message.getState().markDelivery(chatId, clientMessageId, 'failed')
      return sent
    },

    dismissFailed(clientMessageId) {
      outbox.discard(clientMessageId)
      stores.message.getState().removeOptimistic(chatId, clientMessageId)
    },

    flushDraft() {
      synchronizer.flush(chatId)
    },

    reconnect() {
      socket.connect()
    },

    setDraftText(text) {
      stores.composer.getState().setDraftText(chatId, text)
      const draft = stores.composer.getState().drafts[chatId] ?? EMPTY_DRAFT
      synchronizer.update(chatId, {
        text,
        reply_to_message_id: draft.replyToMessageId,
        topic_id: draft.topicId,
      })
    },

    sendFrame: (frame) => socket.send(frame),
    markRead,

    status: () => socket.status(),
    onStatus: (handler) => socket.onStatus(handler),
    sendable,
    onSendable(handler) {
      sendableHandlers.add(handler)
      return () => sendableHandlers.delete(handler)
    },
    onFrame: (handler) => socket.onAnyFrame(handler),
  }
}
