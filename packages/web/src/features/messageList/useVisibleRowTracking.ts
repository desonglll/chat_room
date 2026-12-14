/**
 * Tracks the true visible viewport bounds (immune to Virtuoso's 800–4900px overscan),
 * captures the initial unread divider & per-chat scroll anchor, and persists scroll
 * position across chat switches.
 */
import { useCallback, useEffect, useMemo, useRef, useState, type MutableRefObject } from 'react'
import type { DisplayMessage } from '@tg/core'
import { messageKey } from '@tg/core'
import type { ScrollLocation, VisibleWindow } from './messageListState'
import { rowIndexOf } from './messageListState'
import { loadScrollAnchor, saveScrollAnchor } from './scrollMemory'
import { captureAnchor } from './useMessageListController'
import { findFirstUnreadId, messageTimeMs, visibleRowKeys } from './viewportBounds'

export interface VisibleRowTrackingInput {
  chatId: string
  currentUserId: string
  historyReady: boolean
  liveMessages: readonly DisplayMessage[]
  readCursors: Record<string, string>
  view: VisibleWindow
  totalCount: number
  viewKey: number
  targetMessageId: string
  initialLocation: ScrollLocation | null
  scrollerRef: MutableRefObject<HTMLElement | null>
  atBottomRef: MutableRefObject<boolean>
  pinAt(key: string, top: number): void
}

export function useVisibleRowTracking({
  chatId,
  currentUserId,
  historyReady,
  liveMessages,
  readCursors,
  view,
  totalCount,
  viewKey,
  targetMessageId,
  initialLocation,
  scrollerRef,
  atBottomRef,
  pinAt,
}: VisibleRowTrackingInput) {
  const [topRowKey, setTopRowKey] = useState('')
  const [seenKey, setSeenKey] = useState('')
  const seenTimeRef = useRef(0)
  const capturedUnreadRef = useRef<{ chatId: string; id: string } | null>(null)
  const initialAnchoredRef = useRef(false)
  const syncRafRef = useRef(0)
  const { all } = view

  // Compute unread divider synchronously on first ready render to prevent a post-paint layout jump.
  const unreadDividerId = useMemo(() => {
    if (capturedUnreadRef.current && capturedUnreadRef.current.chatId === chatId) {
      return capturedUnreadRef.current.id
    }
    if (!historyReady) return ''
    const cursor = readCursors[currentUserId] ?? ''
    const firstUnread = findFirstUnreadId(liveMessages, cursor, currentUserId)
    capturedUnreadRef.current = { chatId, id: firstUnread }
    return firstUnread
  }, [chatId, historyReady, liveMessages, readCursors, currentUserId])

  const initialMountLocation = useMemo(() => {
    if (initialLocation) return initialLocation
    if (!historyReady || targetMessageId || initialAnchoredRef.current) return null
    const cursor = readCursors[currentUserId] ?? ''
    const firstUnread = findFirstUnreadId(all, cursor, currentUserId)
    if (firstUnread) {
      const idx = rowIndexOf(view, firstUnread)
      if (idx >= 0 && totalCount - idx > 3) return { index: idx, align: 'start' as const, offset: -24 }
    }
    const saved = loadScrollAnchor(chatId)
    if (saved && !saved.atBottom) {
      const idx = rowIndexOf(view, saved.key)
      if (idx >= 0) return { index: idx, align: 'start' as const, offset: -saved.offsetPx }
    }
    return null
  }, [initialLocation, historyReady, targetMessageId, chatId, currentUserId, all, view, totalCount, readCursors])

  useEffect(() => {
    if (!historyReady || initialAnchoredRef.current) return
    initialAnchoredRef.current = true
    const saved = !unreadDividerId && !targetMessageId ? loadScrollAnchor(chatId) : null
    if (saved && !saved.atBottom) pinAt(saved.key, saved.offsetPx)
  }, [historyReady, unreadDividerId, chatId, targetMessageId, pinAt])

  useEffect(() => {
    return () => {
      const anchor = captureAnchor(scrollerRef.current, atBottomRef.current)
      if (anchor) saveScrollAnchor(chatId, anchor)
    }
  }, [chatId, scrollerRef, atBottomRef])

  useEffect(() => {
    seenTimeRef.current = 0
    setSeenKey('')
    setTopRowKey('')
  }, [viewKey])

  const markSeenMessage = useCallback((message: DisplayMessage | undefined) => {
    if (!message) return
    const key = messageKey(message)
    const time = messageTimeMs(message)
    if (time >= seenTimeRef.current) {
      seenTimeRef.current = time
      setSeenKey((prev) => (prev === key ? prev : key))
    }
  }, [])

  const syncVisibleBounds = useCallback(() => {
    const bounds = visibleRowKeys(scrollerRef.current)
    if (!bounds) return
    setTopRowKey((prev) => (prev === bounds.topKey ? prev : bounds.topKey))
    const bottomMsg = all.find((m) => messageKey(m) === bounds.bottomKey)
    if (bottomMsg) markSeenMessage(bottomMsg)
  }, [all, scrollerRef, markSeenMessage])

  useEffect(() => {
    const scroller = scrollerRef.current
    if (!scroller) return
    const onScroll = () => {
      if (syncRafRef.current) return
      syncRafRef.current = requestAnimationFrame(() => {
        syncRafRef.current = 0
        syncVisibleBounds()
      })
    }
    scroller.addEventListener('scroll', onScroll, { passive: true })
    return () => {
      scroller.removeEventListener('scroll', onScroll)
      if (syncRafRef.current) {
        cancelAnimationFrame(syncRafRef.current)
        syncRafRef.current = 0
      }
    }
  }, [syncVisibleBounds, scrollerRef, viewKey, historyReady])

  return {
    topRowKey,
    seenKey,
    seenTimeRef,
    unreadDividerId,
    initialMountLocation,
    syncVisibleBounds,
    markSeenMessage,
  }
}
