/**
 * Pixel-exact anchor guard for prepends (TG-101, found and verified by the browser
 * benchmark). Virtuoso compensates a prepend through its "upward scrolling" fix, which it
 * skips when the rendered range started at the list's first row both before and after the
 * change — exactly the case of a reader parked at the top while the page lands. The rows
 * then stay shifted down by the prepended height.
 *
 * The same guard makes "back to where you were" pixel-exact: Virtuoso's
 * `initialTopMostItemIndex` positions a remounted list from ESTIMATED row heights, so the
 * remembered row is pinned and corrected as soon as it is measured.
 *
 * The guard pins the topmost visible row right before the controller prepends, then — in a
 * ResizeObserver callback, i.e. after layout and BEFORE paint, and after Virtuoso's own
 * observers — restores that row's offset with a synchronous scrollTop correction. When
 * Virtuoso already compensated, the measured delta is 0 and nothing happens; the guard
 * never double-corrects. It stands down on the first user input so it never fights a
 * reader who starts scrolling.
 */
import { useCallback, useEffect, useRef } from 'react'

/** Long enough to cover Virtuoso's rAF-deferred unshift pipeline plus measurement. */
const GUARD_MS = 600
/** A return may remount the list and fetch nothing, but must wait for its first measure. */
const RESTORE_MS = 1_500
/** Ignore residual upward trackpad inertia for a brief window right after a prepend pins. */
const WHEEL_INERTIA_GRACE_MS = 180
/** Distance from bottom beyond which an upward scrollTop movement disengages bottom stickiness. */
const UPWARD_ESCAPE_GAP_PX = 48

interface PinnedAnchor {
  key: string
  top: number
  pinnedAt: number
  until: number
}

function rowTop(scroller: HTMLElement, key: string): number | null {
  const row = scroller.querySelector<HTMLElement>(`[data-row-key="${CSS.escape(key)}"]`)
  return row ? row.getBoundingClientRect().top - scroller.getBoundingClientRect().top : null
}

export interface PrependAnchorGuard {
  /** Pin the topmost visible row; call right before rows are prepended. */
  pin(): void
  /**
   * Pin a remembered position ("back to where you were"): as soon as `key` is rendered,
   * scroll so its top sits `top` px below the viewport top. Survives a list remount.
   */
  pinAt(key: string, top: number): void
  /**
   * Keep the scroller pinned to the bottom while async content (images, albums, link
   * previews, composer growth) increases scrollHeight. Disengages on the first upward user
   * gesture so it never fights a reader who scrolls up.
   */
  stickToBottom(active: boolean): void
  /** Ref callback for Virtuoso's `scrollerRef`: attaches the guard to the scroller. */
  attach(element: HTMLElement | Window | null): void
  scroller: { current: HTMLElement | null }
}

export function usePrependAnchor(): PrependAnchorGuard {
  const pinned = useRef<PinnedAnchor | null>(null)
  const stickBottom = useRef(true)
  const lastScrollTop = useRef(0)
  const scroller = useRef<HTMLElement | null>(null)
  const detach = useRef<(() => void) | null>(null)

  const pin = useCallback(() => {
    const element = scroller.current
    if (!element) return
    stickBottom.current = false
    const top = element.getBoundingClientRect().top
    for (const row of element.querySelectorAll<HTMLElement>('[data-row-key]')) {
      const rect = row.getBoundingClientRect()
      if (rect.bottom > top + 1) {
        const now = performance.now()
        pinned.current = { key: row.dataset.rowKey ?? '', top: rect.top - top, pinnedAt: now, until: now + GUARD_MS }
        return
      }
    }
  }, [])

  const pinAt = useCallback((key: string, top: number) => {
    stickBottom.current = false
    const now = performance.now()
    pinned.current = { key, top, pinnedAt: now, until: now + RESTORE_MS }
  }, [])

  const stickToBottom = useCallback((active: boolean) => {
    stickBottom.current = active
    if (scroller.current) lastScrollTop.current = scroller.current.scrollTop
  }, [])

  const attach = useCallback((element: HTMLElement | Window | null) => {
    detach.current?.()
    detach.current = null
    scroller.current = element instanceof HTMLElement ? element : null
    const target = scroller.current
    if (!target) return
    lastScrollTop.current = target.scrollTop
    const restore = () => {
      const anchor = pinned.current
      if (anchor) {
        if (performance.now() > anchor.until) {
          pinned.current = null
        } else {
          const top = rowTop(target, anchor.key)
          if (top !== null) {
            const delta = top - anchor.top
            if (Math.abs(delta) >= 1) {
              target.scrollTop += delta
              lastScrollTop.current = target.scrollTop
            }
          }
          return
        }
      }
      if (!stickBottom.current) return
      const gap = target.scrollHeight - target.clientHeight - target.scrollTop
      // If scrollTop moved upward (scrollbar drag, keyboard, momentum), stand down instead of yanking.
      if (gap > UPWARD_ESCAPE_GAP_PX && target.scrollTop < lastScrollTop.current - 4) {
        stickBottom.current = false
        lastScrollTop.current = target.scrollTop
        return
      }
      if (gap > 1) {
        target.scrollTop = target.scrollHeight - target.clientHeight
        lastScrollTop.current = target.scrollTop
      }
    }
    const standDownAll = () => {
      pinned.current = null
      stickBottom.current = false
    }
    const onScroll = () => {
      const gap = target.scrollHeight - target.clientHeight - target.scrollTop
      if (gap > UPWARD_ESCAPE_GAP_PX && target.scrollTop < lastScrollTop.current - 2) {
        stickBottom.current = false
      }
      lastScrollTop.current = target.scrollTop
    }
    const onWheel = (event: WheelEvent) => {
      if (event.deltaY < 0) stickBottom.current = false
      const anchor = pinned.current
      if (!anchor) return
      // Upward inertial wheel ticks right after a prepend should not drop the pin.
      if (event.deltaY < 0 && performance.now() - anchor.pinnedAt < WHEEL_INERTIA_GRACE_MS) return
      pinned.current = null
    }
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'ArrowUp' || event.key === 'PageUp' || event.key === 'Home') {
        standDownAll()
      } else {
        pinned.current = null
      }
    }
    // Created after Virtuoso's observers, so delivered after them within a frame.
    const observer = new ResizeObserver(restore)
    observer.observe(target)
    const list = target.querySelector('[data-testid="virtuoso-item-list"]') ?? target.firstElementChild
    if (list) observer.observe(list)
    target.addEventListener('scroll', onScroll, { passive: true })
    target.addEventListener('wheel', onWheel, { passive: true })
    target.addEventListener('touchstart', standDownAll, { passive: true })
    target.addEventListener('keydown', onKeyDown)
    target.addEventListener('pointerdown', standDownAll)
    detach.current = () => {
      observer.disconnect()
      target.removeEventListener('scroll', onScroll)
      target.removeEventListener('wheel', onWheel)
      target.removeEventListener('touchstart', standDownAll)
      target.removeEventListener('keydown', onKeyDown)
      target.removeEventListener('pointerdown', standDownAll)
    }
  }, [])

  useEffect(() => () => detach.current?.(), [])

  return { pin, pinAt, stickToBottom, attach, scroller }
}
