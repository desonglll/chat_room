/**
 * Browser & Capacitor implementations of `@tg/core`'s injected platform capabilities
 * (architecture.md §2). Resolves relative `/api/...` & `/ws/...` URLs against `serverOrigin()`
 * so bundled Capacitor apps (`capacitor://localhost`, `https://localhost`) talk seamlessly
 * to the remote server while same-origin web hosting pays zero runtime overhead.
 */
import type { CoreClock, CoreSocket, CoreSocketFactory, CoreStorage, FetchLike } from '@tg/core'
import { isCrossOriginApi, resolveServerUrl, resolveSocketUrl } from './origin'
import { getNativePlugin } from './native/detect'
import type { CapacitorClipboardPlugin } from './native/types'

const MEDIA_URL_KEYS = new Set([
  'download_url',
  'thumbnail_url',
  'file_url',
  'image_url',
  'avatar_emoji',
  'thumbnail_path',
  'url',
])

function rewriteMediaPaths(value: unknown): unknown {
  if (Array.isArray(value)) {
    for (let i = 0; i < value.length; i += 1) value[i] = rewriteMediaPaths(value[i])
    return value
  }
  if (value && typeof value === 'object') {
    const record = value as Record<string, unknown>
    for (const key of Object.keys(record)) {
      const child = record[key]
      if (typeof child === 'string' && MEDIA_URL_KEYS.has(key) && child.startsWith('/api/')) {
        record[key] = resolveServerUrl(child)
      } else if (child && typeof child === 'object') {
        rewriteMediaPaths(child)
      }
    }
  }
  return value
}

/**
 * `window.fetch` invoked ON `window`, resolving relative `/api/...` paths for Capacitor.
 * When talking cross-origin, relative `/api/...` media URLs in JSON responses are rewritten
 * to absolute server URLs so every `<img>`/`<video>`/`<audio>` works without per-site patches.
 */
export const browserFetch: FetchLike = async (path, init) => {
  const response = await window.fetch(resolveServerUrl(path), init)
  if (!isCrossOriginApi()) return response
  const contentType = response.headers.get('content-type') ?? ''
  if (!contentType.includes('application/json')) return response
  const rawJson = response.json.bind(response)
  // Define on the real Response instance (not a Proxy) because JavaScriptCore / iOS WKWebView
  // rejects invoking native Response getters (`ok`, `status`, `headers`) on a Proxy receiver.
  Object.defineProperty(response, 'json', {
    value: async () => rewriteMediaPaths(await rawJson()),
    configurable: true,
  })
  return response
}

/** `localStorage` behind try/catch so restricted windows still boot cleanly. */
export const browserStorage: CoreStorage = {
  getItem(key) {
    try {
      return window.localStorage.getItem(key)
    } catch {
      return null
    }
  },
  setItem(key, value) {
    try {
      window.localStorage.setItem(key, value)
    } catch {
      // Storage unavailable — session simply does not survive a refresh.
    }
  },
  removeItem(key) {
    try {
      window.localStorage.removeItem(key)
    } catch {
      // Nothing to remove if nothing could be stored.
    }
  },
}

export const browserClock: CoreClock = {
  now: () => Date.now(),
  setTimeout: (callback, delayMs) => window.setTimeout(callback, delayMs),
  clearTimeout: (handle) => window.clearTimeout(handle as number),
}

/** WHATWG `WebSocket` → `CoreSocket`: handler properties, string frames only. */
export const createBrowserSocket: CoreSocketFactory = (url) => {
  const ws = new WebSocket(url)
  const socket: CoreSocket = {
    send: (data) => ws.send(data),
    close: (code, reason) => ws.close(code, reason),
    onopen: null,
    onmessage: null,
    onclose: null,
    onerror: null,
  }
  ws.onopen = () => socket.onopen?.()
  ws.onmessage = (event) => {
    if (typeof event.data !== 'string') return
    if (isCrossOriginApi() && event.data.includes('"/api/')) {
      try {
        socket.onmessage?.(JSON.stringify(rewriteMediaPaths(JSON.parse(event.data))))
        return
      } catch {
        // Fall through with original payload.
      }
    }
    socket.onmessage?.(event.data)
  }
  ws.onclose = (event) => socket.onclose?.({ code: event.code, reason: event.reason })
  ws.onerror = () => socket.onerror?.()
  return socket
}

/** `/ws/:room_id` URL (same-origin on Web, configured server origin on Capacitor). */
export function chatSocketUrl(chatId: string): string {
  return resolveSocketUrl(`/ws/${encodeURIComponent(chatId)}`)
}

/** `/ws/account` URL: cross-chat new-message events and unread snapshots. */
export function accountSocketUrl(): string {
  return resolveSocketUrl('/ws/account')
}

/** Whether the page is on screen: a hidden tab must not advance read cursors. */
export function pageVisible(): boolean {
  return typeof document === 'undefined' || document.visibilityState === 'visible'
}

/** Whether the tab is both visible AND focused (so a background window never fires read receipts). */
export function pageActive(): boolean {
  if (typeof document === 'undefined') return true
  if (document.visibilityState !== 'visible') return false
  return typeof document.hasFocus === 'function' ? document.hasFocus() : true
}

/** Subscribe to page visibility changes; returns the unsubscribe function. */
export function onPageVisible(handler: () => void): () => void {
  const listener = () => {
    if (pageVisible()) handler()
  }
  document.addEventListener('visibilitychange', listener)
  return () => document.removeEventListener('visibilitychange', listener)
}

/** Subscribe to page becoming visible OR window gaining focus. */
export function onPageActive(handler: () => void): () => void {
  const listener = () => {
    if (pageActive()) handler()
  }
  document.addEventListener('visibilitychange', listener)
  window.addEventListener('focus', listener)
  return () => {
    document.removeEventListener('visibilitychange', listener)
    window.removeEventListener('focus', listener)
  }
}

/** Clipboard write: uses Capacitor Clipboard natively on iOS/Android, Web Clipboard in browser. */
export async function copyText(text: string): Promise<boolean> {
  const nativeClipboard = getNativePlugin<CapacitorClipboardPlugin>('Clipboard')
  if (nativeClipboard) {
    try {
      await nativeClipboard.write({ string: text })
      return true
    } catch {
      // Fall through to Web Clipboard API.
    }
  }
  try {
    await navigator.clipboard.writeText(text)
    return true
  } catch {
    return false
  }
}
