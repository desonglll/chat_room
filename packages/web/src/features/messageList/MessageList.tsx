/**
 * The virtual message list (TG-101): react-virtuoso in reverse-list mode.
 *
 * - Prepend without a jump: `firstItemIndex` drops by exactly the rows inserted
 *   (controller), and the hidden lead keeps the first visible row's layout final.
 * - Older pages prefetch when the first visible row is within PREFETCH_ROWS of the top.
 * - Follows new messages only when already at the bottom (or when the reader sent one).
 * - Jump-to-message, "back to where you were", sticky date pill, unread-counting FAB.
 *
 * Virtuoso gets `totalCount` + index-based `itemContent` rather than a `data` array, so a
 * 100k-message window costs no per-render row objects: an absolute index maps to
 * `all[index - firstItemIndex + hidden]`.
 */
import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import type { ListRange, VirtuosoHandle } from 'react-virtuoso'
import { Virtuoso } from 'react-virtuoso'
import type { DisplayMessage } from '@tg/core'
import { chatListStore, localDayKey, messageKey, messageStore, selectChatById, selectTimeline } from '@tg/core'
import { useStore } from 'zustand/react'
import { Spinner, usePrefersReducedMotion } from '@tg/ui'
import { registerChatJumper } from '../chat/chatJumpBus'
import { dayLabel } from './dayLabel'
import { renderDefaultMessage } from './DefaultMessage'
import { MessageListActionsContext } from './messageListActions'
import type { MessageListApi } from './messageListController'
import { BottomLoader, FloatingDate, JumpNotice, ScrollButton, TopLoader } from './MessageListOverlays'
import { MessageRow } from './MessageRow'
import type { RenderMessage } from './renderContract'
import { usePrependAnchor } from './usePrependAnchor'
import { usePrependOverscan } from './usePrependOverscan'
import { captureAnchor, useMessageListController } from './useMessageListController'
import { useVisibleRowTracking } from './useVisibleRowTracking'
import { countUnseenIncoming } from './viewportBounds'
import { t } from '../../i18n/index'

export const PREFETCH_ROWS = 20
/** Median row height of a text message; Virtuoso's estimate before measuring. */
export const ESTIMATED_ROW_HEIGHT = 56
const DATE_PILL_LINGER_MS = 1_000
const AT_BOTTOM_THRESHOLD_PX = 120
const SMOOTH_SCROLL_MAX_ROWS = 40
const EMPTY_SELECTION: ReadonlySet<string> = new Set()

export interface MessageListProps {
  chatId: string
  currentUserId: string
  renderMessage?: RenderMessage
  selectedMessageIds?: ReadonlySet<string>
  /** Deep-link target (`?message=`): jumps whenever it changes to a non-empty id. */
  targetMessageId?: string
  /** Called after `targetMessageId` has been acted on so the host can clear `?message=`. */
  onTargetConsumed?: (() => void) | undefined
  /** Reports bottom-of-live-list state so `chatSession` only marks read when truly at bottom. */
  onAtBottomChange?: ((atBottom: boolean) => void) | undefined
  /** Test/benchmark injection; defaults to the chat's REST history endpoints. */
  api?: MessageListApi
}

export function MessageList({
  chatId,
  currentUserId,
  renderMessage = renderDefaultMessage,
  selectedMessageIds = EMPTY_SELECTION,
  targetMessageId = '',
  onTargetConsumed,
  onAtBottomChange,
  api,
}: MessageListProps) {
  const timeline = useStore(messageStore, selectTimeline(chatId))
  const chatType = useStore(chatListStore, (state) => selectChatById(chatId)(state)?.chat_type)
  const reducedMotion = usePrefersReducedMotion()
  const anchorGuard = usePrependAnchor()
  const { controller, state, view, entries } = useMessageListController({
    chatId,
    currentUserId,
    showGroupIdentity: chatType === 'group' || chatType === 'supergroup',
    channel: chatType === 'channel',
    live: timeline.messages,
    api,
    onBeforePrepend: anchorGuard.pin,
  })
  const virtuosoRef = useRef<VirtuosoHandle>(null)
  const scrollerRef = anchorGuard.scroller
  const rangeRef = useRef<ListRange>({ startIndex: 0, endIndex: 0 })
  const atBottomRef = useRef(true)
  const [atBottom, setAtBottom] = useState(true)
  const [scrolling, setScrolling] = useState(false)
  const lastOwnKeyRef = useRef('')
  const lingerRef = useRef<ReturnType<typeof setTimeout> | null>(null)

  const { all, hidden } = view
  const totalCount = all.length - hidden
  const { firstItemIndex } = state
  const overscan = usePrependOverscan(state.loadingOlder)
  const at = useCallback((absolute: number) => absolute - firstItemIndex + hidden, [firstItemIndex, hidden])
  const today = localDayKey(Date.now())

  const { topRowKey, seenKey, seenTimeRef, unreadDividerId, initialMountLocation, syncVisibleBounds, markSeenMessage } =
    useVisibleRowTracking({
      chatId,
      currentUserId,
      historyReady: timeline.historyReady,
      liveMessages: timeline.messages,
      readCursors: timeline.readCursors,
      view,
      totalCount,
      viewKey: state.viewKey,
      targetMessageId,
      initialLocation: state.initialLocation,
      scrollerRef,
      atBottomRef,
      pinAt: anchorGuard.pinAt,
    })

  // A jump request from the controller (in-list target, return, go-to-latest).
  useEffect(() => {
    const request = state.scrollRequest
    if (!request) return
    if (request.index === 'LAST') anchorGuard.stickToBottom(true)
    else anchorGuard.stickToBottom(false)
    const range = rangeRef.current
    const target = request.index === 'LAST' ? totalCount - 1 : request.index
    const distance = Math.abs(target + firstItemIndex - (range.startIndex + range.endIndex) / 2)
    const smooth = request.smooth && !reducedMotion && distance <= SMOOTH_SCROLL_MAX_ROWS
    virtuosoRef.current?.scrollToIndex({
      index: request.index,
      align: request.align,
      behavior: smooth ? 'smooth' : 'auto',
      ...(request.offset !== undefined ? { offset: request.offset } : {}),
    })
  }, [state.scrollRequest?.seq])

  // Deep links: jump once per distinct target, as soon as history has arrived, then clear `?message=`.
  useEffect(() => {
    if (!targetMessageId || !timeline.historyReady) return
    void controller.jumpTo(targetMessageId, captureAnchor(scrollerRef.current, atBottomRef.current))
    onTargetConsumed?.()
  }, [targetMessageId, timeline.historyReady, controller, onTargetConsumed, scrollerRef])

  // Own send (optimistic text OR HTTP media/sticker/voice/poll/forward): always follow to bottom.
  const lastLive = timeline.messages[timeline.messages.length - 1]
  const lastLiveKey = lastLive ? messageKey(lastLive) : ''
  const isOwnNewSend =
    lastLive?.type === 'broadcast' &&
    lastLive.sender_id === currentUserId &&
    (lastLive.delivery_state === 'sending' || lastLive.motion === 'outgoing')
  useEffect(() => {
    if (!isOwnNewSend || !lastLiveKey || lastLiveKey === lastOwnKeyRef.current) return
    lastOwnKeyRef.current = lastLiveKey
    anchorGuard.stickToBottom(true)
    if (state.mode === 'detached' || !atBottomRef.current) controller.goToLatest()
  }, [isOwnNewSend, lastLiveKey, state.mode, controller, anchorGuard])

  useEffect(
    () => () => {
      if (lingerRef.current !== null) clearTimeout(lingerRef.current)
    },
    [],
  )

  const lastMessage = all[all.length - 1]
  const handleAtBottom = useCallback(
    (value: boolean) => {
      atBottomRef.current = value
      setAtBottom(value)
      anchorGuard.stickToBottom(value && state.mode === 'live')
      onAtBottomChange?.(value && state.mode === 'live')
      if (value && state.mode === 'live') {
        controller.clearReturnAnchors()
        return
      }
      if (!value && state.mode === 'live') markSeenMessage(lastMessage)
    },
    [state.mode, lastMessage, anchorGuard, onAtBottomChange, controller, markSeenMessage],
  )

  const jumpToMessage = useCallback(
    (messageId: string) => void controller.jumpTo(messageId, captureAnchor(scrollerRef.current, atBottomRef.current)),
    [controller, scrollerRef],
  )
  useEffect(() => registerChatJumper(chatId, jumpToMessage), [chatId, jumpToMessage])
  const actions = useMemo(() => ({ jumpToMessage }), [jumpToMessage])

  const handleRange = useCallback(
    (range: ListRange) => {
      rangeRef.current = range
      if (timeline.historyReady && range.startIndex - firstItemIndex < PREFETCH_ROWS) void controller.loadOlder()
      if (state.mode === 'detached' && firstItemIndex + totalCount - 1 - range.endIndex < PREFETCH_ROWS) {
        void controller.loadNewer()
      }
      syncVisibleBounds()
    },
    [controller, firstItemIndex, state.mode, totalCount, timeline.historyReady, syncVisibleBounds],
  )

  const handleScrolling = useCallback((active: boolean) => {
    if (lingerRef.current !== null) clearTimeout(lingerRef.current)
    if (active) setScrolling(true)
    else lingerRef.current = setTimeout(() => setScrolling(false), DATE_PILL_LINGER_MS)
  }, [])

  const followOutput = useCallback(
    (isAtBottom: boolean) => {
      if (state.mode !== 'live') return false
      const last = timeline.messages[timeline.messages.length - 1]
      const motion = last && last.type !== 'upload' ? last.motion : undefined
      const animated = !reducedMotion && motion !== undefined && motion !== 'none'
      const smooth = animated ? 'smooth' : 'auto'
      const ownSend =
        last?.type === 'broadcast' &&
        last.sender_id === currentUserId &&
        (last.delivery_state === 'sending' || last.motion === 'outgoing')
      if (ownSend) return smooth
      return isAtBottom ? smooth : false
    },
    [state.mode, reducedMotion, timeline.messages, currentUserId],
  )

  const itemContent = useCallback(
    (absolute: number) => {
      const index = at(absolute)
      const message = all[index]
      const entry = entries[index]
      if (!message || !entry) return <div className="tg-mlist__row" style={{ height: ESTIMATED_ROW_HEIGHT }} />
      const id = message.type === 'broadcast' ? message.message_id : ''
      return (
        <MessageRow
          message={message}
          entry={entry}
          dayText={entry.startsDay ? dayLabel(entry.day, today) : ''}
          unreadStart={id !== '' && id === unreadDividerId}
          highlighted={id !== '' && id === state.highlightedId}
          selected={id !== '' && selectedMessageIds.has(id)}
          renderMessage={renderMessage}
        />
      )
    },
    [all, at, entries, today, unreadDividerId, state.highlightedId, selectedMessageIds, renderMessage],
  )

  const computeItemKey = useCallback(
    (absolute: number) => entries[at(absolute)]?.key ?? `row-${absolute}`,
    [entries, at],
  )

  const unread =
    state.mode === 'detached'
      ? countIncoming(timeline.messages.slice(state.detachedLiveMark), currentUserId)
      : atBottom
        ? 0
        : countUnseenIncoming(all, seenKey, seenTimeRef.current, currentUserId)
  const fabVisible = state.returnAnchor !== null || state.mode === 'detached' || !atBottom
  const topEntry = useMemo(
    () => (topRowKey ? entries.find((entry) => entry.key === topRowKey) : entries[at(rangeRef.current.startIndex)]),
    [entries, topRowKey, at],
  )

  if (!timeline.historyReady && timeline.messages.length === 0 && state.mode === 'live') {
    return (
      <div className="tg-mlist tg-mlist--state">
        <Spinner label={t('w.messageList.b298c8')} />
      </div>
    )
  }
  if (totalCount === 0) {
    return (
      <div className="tg-mlist tg-mlist--state">
        <p className="tg-messages__empty-pill">{t('w.messageList.7bd220')}</p>
      </div>
    )
  }

  return (
    <MessageListActionsContext.Provider value={actions}>
      <div className="tg-mlist">
        <Virtuoso
          key={state.viewKey}
          ref={virtuosoRef}
          className="tg-mlist__scroller"
          scrollerRef={anchorGuard.attach}
          firstItemIndex={firstItemIndex}
          totalCount={totalCount}
          initialTopMostItemIndex={initialMountLocation ?? { index: 'LAST', align: 'end' }}
          defaultItemHeight={ESTIMATED_ROW_HEIGHT}
          increaseViewportBy={overscan}
          alignToBottom
          skipAnimationFrameInResizeObserver
          followOutput={followOutput}
          atBottomThreshold={AT_BOTTOM_THRESHOLD_PX}
          atBottomStateChange={handleAtBottom}
          rangeChanged={handleRange}
          isScrolling={handleScrolling}
          startReached={() => {
            if (timeline.historyReady) void controller.loadOlder()
          }}
          endReached={() => void controller.loadNewer()}
          computeItemKey={computeItemKey}
          itemContent={itemContent}
        />
        <FloatingDate text={topEntry ? dayLabel(topEntry.day, today) : ''} visible={scrolling} />
        <TopLoader active={state.loadingOlder} />
        <BottomLoader active={state.loadingNewer} />
        <JumpNotice text={state.notice} onDismiss={controller.dismissNotice} />
        <ScrollButton
          visible={fabVisible}
          returning={state.returnAnchor !== null}
          unread={unread}
          busy={state.jumping}
          onClick={() => {
            const anchor = state.returnAnchor
            if (!anchor) {
              anchorGuard.stickToBottom(true)
              controller.goToLatest()
              return
            }
            if (!anchor.atBottom) anchorGuard.pinAt(anchor.key, anchor.offsetPx)
            void controller.returnToAnchor()
          }}
        />
      </div>
    </MessageListActionsContext.Provider>
  )
}

function countIncoming(messages: DisplayMessage[], currentUserId: string): number {
  return messages.filter(
    (message) => message.type === 'broadcast' && message.sender_id !== currentUserId && !message.recalled_at,
  ).length
}
