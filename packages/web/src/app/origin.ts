/**
 * Single source of truth for the backend server origin.
 *
 * - Same-origin web deployments leave `VITE_API_BASE` unset → `serverOrigin()` returns `''`
 *   and every `/api/...` URL stays relative.
 * - Bundled Capacitor apps (`capacitor://localhost` / `https://localhost`) set `VITE_API_BASE`
 *   (defaulting to `https://chat.sd-machine.online`) and also allow an explicit runtime override
 *   persisted under `tg.server_origin.v1`.
 */
import { isNativeApp } from './native/detect'

export const SERVER_ORIGIN_STORAGE_KEY = 'tg.server_origin.v1'
const DEFAULT_NATIVE_ORIGIN = 'https://chat.sd-machine.online'

function normalizeOrigin(raw: string | null | undefined): string {
  if (!raw) return ''
  const trimmed = raw.trim().replace(/\/+$/, '')
  if (!trimmed) return ''
  try {
    const parsed = new URL(trimmed)
    if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') return ''
    return parsed.origin
  } catch {
    return ''
  }
}

function readStoredOrigin(): string {
  try {
    return typeof window !== 'undefined' ? normalizeOrigin(window.localStorage.getItem(SERVER_ORIGIN_STORAGE_KEY)) : ''
  } catch {
    return ''
  }
}

/** Configured remote backend origin (`https://...`), or `''` for same-origin web hosting. */
export function serverOrigin(): string {
  const stored = readStoredOrigin()
  if (stored) return stored
  const envOrigin = normalizeOrigin(import.meta.env.VITE_API_BASE as string | undefined)
  if (envOrigin) return envOrigin
  return isNativeApp() ? DEFAULT_NATIVE_ORIGIN : ''
}

/** Persist or clear a runtime server origin override (used by QA / self-hosted mobile users). */
export function setServerOrigin(origin: string | null): string {
  const normalized = normalizeOrigin(origin)
  try {
    if (normalized) window.localStorage.setItem(SERVER_ORIGIN_STORAGE_KEY, normalized)
    else window.localStorage.removeItem(SERVER_ORIGIN_STORAGE_KEY)
  } catch {
    // Ignore restricted storage environments.
  }
  return serverOrigin()
}

/** Origin used when constructing shareable public links (never `capacitor://localhost`). */
export function publicOrigin(): string {
  const remote = serverOrigin()
  if (remote) return remote
  if (typeof globalThis !== 'undefined' && globalThis.location?.origin) {
    const origin = globalThis.location.origin
    if (origin.startsWith('http://') || origin.startsWith('https://')) return origin
  }
  return DEFAULT_NATIVE_ORIGIN
}

/** True when the UI runs on a different origin than the API server (e.g. Capacitor WebView). */
export function isCrossOriginApi(): boolean {
  const remote = serverOrigin()
  if (!remote) return false
  if (typeof window === 'undefined') return true
  return window.location.origin !== remote
}

/**
 * Resolve a server-relative path (`/api/...`) to an absolute URL when talking to a remote origin.
 * Already-absolute URLs (`https://...`, `blob:`, `data:`) pass through untouched.
 */
export function resolveServerUrl(path: string): string {
  if (!path || !path.startsWith('/')) return path
  const origin = serverOrigin()
  return origin ? `${origin}${path}` : path
}

/** Resolve a `/ws/...` path to `ws://` or `wss://` matching the active backend origin. */
export function resolveSocketUrl(path: string): string {
  const origin = serverOrigin()
  if (origin) {
    const parsed = new URL(origin)
    const scheme = parsed.protocol === 'https:' ? 'wss' : 'ws'
    return `${scheme}://${parsed.host}${path}`
  }
  const scheme = window.location.protocol === 'https:' ? 'wss' : 'ws'
  return `${scheme}://${window.location.host}${path}`
}
