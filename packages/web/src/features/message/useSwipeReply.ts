/**
 * Mobile touch swipe-left-to-reply gesture on a message row (Telegram iOS/Android feel).
 * Direct DOM transform during drag (zero React re-renders per touchmove), damped past
 * the trigger threshold, strictly yields to vertical scroll, and snaps back cleanly.
 */
import { useCallback, useRef, type TouchEvent } from 'react'

const AXIS_LOCK_PX = 10
const TRIGGER_PX = 48
const MAX_PULL_PX = 64

export function useSwipeReply(onReply: (() => void) | undefined, disabled: boolean) {
  const columnRef = useRef<HTMLDivElement>(null)
  const indicatorRef = useRef<HTMLSpanElement>(null)
  const gesture = useRef<{ x: number; y: number; locked: 'none' | 'x' | 'y'; dx: number } | null>(null)

  const applyOffset = useCallback((dx: number, animate: boolean) => {
    const col = columnRef.current
    const ind = indicatorRef.current
    if (col) {
      col.style.transition = animate ? '' : 'none'
      col.style.transform = dx === 0 ? '' : `translate3d(${dx}px, 0, 0)`
    }
    if (ind) {
      const progress = Math.min(1, Math.abs(dx) / TRIGGER_PX)
      ind.style.opacity = progress > 0.08 ? String(progress) : ''
      ind.style.transform = progress > 0.08 ? `scale(${0.65 + 0.35 * progress})` : ''
      if (progress >= 1) ind.setAttribute('data-armed', '')
      else ind.removeAttribute('data-armed')
    }
  }, [])

  const onTouchStart = useCallback(
    (event: TouchEvent) => {
      if (disabled || !onReply || event.touches.length !== 1) return
      const touch = event.touches[0]!
      gesture.current = { x: touch.clientX, y: touch.clientY, locked: 'none', dx: 0 }
    },
    [disabled, onReply],
  )

  const onTouchMove = useCallback(
    (event: TouchEvent) => {
      const g = gesture.current
      if (!g || event.touches.length !== 1) return
      const touch = event.touches[0]!
      const dx = touch.clientX - g.x
      const dy = touch.clientY - g.y
      if (g.locked === 'none') {
        if (Math.abs(dy) > AXIS_LOCK_PX && Math.abs(dy) >= Math.abs(dx)) {
          g.locked = 'y'
          return
        }
        if (dx < -AXIS_LOCK_PX && Math.abs(dx) > Math.abs(dy) * 1.2) {
          g.locked = 'x'
        } else {
          return
        }
      }
      if (g.locked !== 'x') return
      const raw = Math.min(0, dx)
      const abs = Math.abs(raw)
      // Damping past the trigger threshold so the pull feels physical, not a hard wall.
      const damped = abs <= TRIGGER_PX ? abs : TRIGGER_PX + (abs - TRIGGER_PX) * 0.35
      g.dx = -Math.min(MAX_PULL_PX, damped)
      applyOffset(g.dx, false)
    },
    [applyOffset],
  )

  const finish = useCallback(
    (commit: boolean) => {
      const g = gesture.current
      gesture.current = null
      if (!g || g.locked !== 'x') return
      const armed = commit && Math.abs(g.dx) >= TRIGGER_PX
      applyOffset(0, true)
      if (armed) {
        if (typeof navigator !== 'undefined' && typeof navigator.vibrate === 'function') {
          navigator.vibrate(10)
        }
        onReply?.()
      }
    },
    [applyOffset, onReply],
  )

  return {
    columnRef,
    indicatorRef,
    touchProps:
      disabled || !onReply
        ? {}
        : {
            onTouchStart,
            onTouchMove,
            onTouchEnd: () => finish(true),
            onTouchCancel: () => finish(false),
          },
  }
}
