/**
 * Mobile viewport & anti-pull-to-refresh guard (OP-203):
 * 1. Keeps `--tg-viewport-height` synced to `window.visualViewport.height` so opening
 *    a mobile virtual keyboard resizes the shell instead of pushing the header off-screen.
 * 2. Prevents vertical touch-scroll chaining to the document root (stopping accidental
 *    browser pull-to-refresh and whole-page rubber-banding on iOS Safari & Android Chrome)
 *    while preserving native inertial scrolling inside every scrollable container.
 */

function findVerticalScroller(target: EventTarget | null): HTMLElement | null {
  let node = target instanceof Element ? target : null
  while (node && node !== document.body && node !== document.documentElement) {
    if (node instanceof HTMLElement) {
      const style = window.getComputedStyle(node)
      const overflowY = style.overflowY
      if ((overflowY === 'auto' || overflowY === 'scroll') && node.scrollHeight > node.clientHeight + 1) {
        return node
      }
    }
    node = node.parentElement
  }
  return null
}

function isTouchExempt(target: EventTarget | null): boolean {
  if (!(target instanceof Element)) return false
  if (target.closest('input[type="range"], [data-tg-touch-free]')) return true
  return false
}

import { isNativeApp } from './native/detect'

export function bindMobileViewport(): () => void {
  if (typeof window === 'undefined' || typeof document === 'undefined') return () => undefined

  const root = document.documentElement
  const vv = window.visualViewport
  const native = isNativeApp()

  const syncHeight = () => {
    if (native) {
      // Native iOS EchoRootViewController & Android MainActivity resize the WebView frame
      // directly above the native composer & IME — 100% is always the exact visible viewport.
      root.style.setProperty('--tg-viewport-height', '100%')
      root.style.setProperty('--tg-viewport-offset-top', '0px')
      if (window.scrollY !== 0 || window.scrollX !== 0) {
        window.scrollTo(0, 0)
      }
      return
    }
    const height = vv ? vv.height : window.innerHeight
    const offsetTop = vv ? Math.max(0, vv.offsetTop) : 0
    if (height > 0) {
      root.style.setProperty('--tg-viewport-height', `${Math.round(height)}px`)
    }
    root.style.setProperty('--tg-viewport-offset-top', `${Math.round(offsetTop)}px`)
    const keyboardDelta = vv ? window.innerHeight - vv.height : 0
    if (keyboardDelta > 120) {
      root.setAttribute('data-keyboard-open', 'true')
      root.style.setProperty('--tg-keyboard-height', `${Math.round(keyboardDelta)}px`)
    } else {
      root.removeAttribute('data-keyboard-open')
      root.style.removeProperty('--tg-keyboard-height')
    }
    if (window.scrollY !== 0 || window.scrollX !== 0) {
      window.scrollTo(0, 0)
    }
  }

  syncHeight()
  window.addEventListener('resize', syncHeight, { passive: true })
  vv?.addEventListener('resize', syncHeight, { passive: true })
  vv?.addEventListener('scroll', syncHeight, { passive: true })

  let startX = 0
  let startY = 0
  let activeScroller: HTMLElement | null = null

  const onTouchStart = (event: TouchEvent) => {
    if (event.touches.length !== 1) return
    const touch = event.touches[0]!
    startX = touch.clientX
    startY = touch.clientY
    activeScroller = findVerticalScroller(event.target)
  }

  const onTouchMove = (event: TouchEvent) => {
    if (event.touches.length !== 1 || !event.cancelable) return
    if (isTouchExempt(event.target)) return
    const touch = event.touches[0]!
    const dx = touch.clientX - startX
    const dy = touch.clientY - startY
    // Only guard predominantly vertical gestures so horizontal swipes (archive/back) work naturally.
    if (Math.abs(dy) <= Math.abs(dx)) return

    const scroller = activeScroller
    if (!scroller) {
      event.preventDefault()
      return
    }
    const atTop = scroller.scrollTop <= 0
    const atBottom = scroller.scrollTop + scroller.clientHeight >= scroller.scrollHeight - 1
    if ((dy > 0 && atTop) || (dy < 0 && atBottom)) {
      event.preventDefault()
    }
  }

  const onTouchEnd = () => {
    activeScroller = null
  }

  document.addEventListener('touchstart', onTouchStart, { passive: true })
  document.addEventListener('touchmove', onTouchMove, { passive: false })
  document.addEventListener('touchend', onTouchEnd, { passive: true })
  document.addEventListener('touchcancel', onTouchEnd, { passive: true })

  return () => {
    window.removeEventListener('resize', syncHeight)
    vv?.removeEventListener('resize', syncHeight)
    vv?.removeEventListener('scroll', syncHeight)
    document.removeEventListener('touchstart', onTouchStart)
    document.removeEventListener('touchmove', onTouchMove)
    document.removeEventListener('touchend', onTouchEnd)
    document.removeEventListener('touchcancel', onTouchEnd)
  }
}
