/**
 * Typed bridge over the native iOS (UIKit) & Android (Kotlin) Telegram-parity
 * chat composer bar hosted by `EchoNative`. Zero runtime overhead on Web.
 */
import { getNativePlugin, isNativeApp } from './detect'
import type {
  EchoNativePlugin,
  NativeComposerAction,
  NativeComposerConfig,
  NativeComposerHeightEvent,
  NativeComposerTextEvent,
  NativeComposerTheme,
  PluginListenerHandle,
} from './types'

const plugin = () => getNativePlugin<EchoNativePlugin>('EchoNative')

export function supportsNativeComposer(): boolean {
  if (!isNativeApp()) return false
  const native = plugin()
  return typeof native?.configureComposer === 'function'
}

/** Normalize `#rgb`, `#rrggbb`, or `rgb(r, g, b)` CSS color strings to `#rrggbb` for Swift/Kotlin. */
export function normalizeHexColor(raw: string): string {
  const value = raw.trim()
  if (/^#[0-9a-fA-F]{6}$/.test(value)) return value.toLowerCase()
  if (/^#[0-9a-fA-F]{3}$/.test(value)) {
    const [, r, g, b] = value
    return `#${r}${r}${g}${g}${b}${b}`.toLowerCase()
  }
  const rgb = /^rgba?\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})/.exec(value)
  if (rgb) {
    const toHex = (n: string) =>
      Math.max(0, Math.min(255, Number(n)))
        .toString(16)
        .padStart(2, '0')
    return `#${toHex(rgb[1]!)}${toHex(rgb[2]!)}${toHex(rgb[3]!)}`
  }
  return ''
}

/** Read active semantic CSS theme tokens so the native bar matches Day/Night/Accents live. */
export function readNativeComposerTheme(): NativeComposerTheme {
  const root = document.documentElement
  const isDark = root.getAttribute('data-tg-theme') === 'night'
  const styles = getComputedStyle(root)
  const read = (prop: string) => normalizeHexColor(styles.getPropertyValue(prop))
  return {
    bg: read('--tg-bg'),
    surface: read('--tg-surface'),
    fieldBg: read('--tg-surface-hover'),
    text: read('--tg-text-primary'),
    secondaryText: read('--tg-text-secondary'),
    accent: read('--tg-accent'),
    divider: read('--tg-divider'),
    danger: read('--tg-text-danger'),
    isDark,
  }
}

export async function configureNativeComposer(config: NativeComposerConfig): Promise<void> {
  const native = plugin()
  if (!native?.configureComposer) return
  try {
    await native.configureComposer(config)
  } catch {
    // Non-fatal fallback if plugin method is unavailable during hot reload.
  }
}

export async function hideNativeComposer(): Promise<void> {
  await configureNativeComposer({ visible: false })
}

export async function setNativeComposerText(
  text: string,
  selectionStart?: number,
  selectionEnd?: number,
): Promise<void> {
  const native = plugin()
  if (!native?.setComposerText) return
  try {
    await native.setComposerText({
      text,
      ...(selectionStart !== undefined ? { selectionStart } : {}),
      ...(selectionEnd !== undefined ? { selectionEnd } : {}),
    })
  } catch {
    // Non-fatal sync guard.
  }
}

export async function focusNativeComposer(): Promise<void> {
  const native = plugin()
  if (!native?.focusComposer) return
  try {
    await native.focusComposer()
  } catch {
    // Non-fatal.
  }
}

export async function blurNativeComposer(): Promise<void> {
  const native = plugin()
  if (!native?.blurComposer) return
  try {
    await native.blurComposer()
  } catch {
    // Non-fatal.
  }
}

export interface NativeComposerHandlers {
  onTextChange?: (event: NativeComposerTextEvent) => void
  onSend?: (event: { text: string }) => void
  onAction?: (event: { action: NativeComposerAction }) => void
  onHeightChange?: (event: NativeComposerHeightEvent) => void
}

export function subscribeNativeComposerEvents(handlers: NativeComposerHandlers): () => void {
  const native = plugin()
  if (!native?.addListener) return () => undefined
  const handles: Array<PluginListenerHandle | Promise<PluginListenerHandle>> = []
  if (handlers.onTextChange) {
    handles.push(native.addListener('composerTextChange', handlers.onTextChange))
  }
  if (handlers.onSend) {
    handles.push(native.addListener('composerSend', handlers.onSend))
  }
  if (handlers.onAction) {
    handles.push(native.addListener('composerAction', handlers.onAction))
  }
  if (handlers.onHeightChange) {
    handles.push(native.addListener('composerHeightChange', handlers.onHeightChange))
  }
  return () => {
    for (const pending of handles) {
      // Capacitor's native-bridge returns a synchronous `{ remove }` handle (not a Promise)
      // on iOS/Android plugins, while JS proxies/mocks may return `Promise<PluginListenerHandle>`.
      void Promise.resolve(pending)
        .then((handle) => handle?.remove?.())
        .catch(() => undefined)
    }
  }
}
