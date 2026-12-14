/**
 * Lazy-loaded native Capacitor bootstrap (`isNativeApp() === true` only).
 * Wires StatusBar theme sync, Keyboard viewport & safe-area toggle, App lifecycle
 * (session revalidate + WS reconnect + draft flush), Universal/App Links, Android
 * hardware Back button stack, Network monitoring, Keychain/Keystore session mirror,
 * and SplashScreen dismissal.
 */
import type { AuthStore, SettingsStore } from '@tg/core'
import { apiClient } from '../client'
import { browserStorage } from '../platform'
import { revalidateSession, SESSION_STORAGE_KEY } from '../session'
import { getNativePlugin, nativePlatform } from './detect'
import { getSecureItem, removeSecureItem, setSecureItem, syncNativeWindowTheme } from './echoNative'
import { subscribeNativeComposerEvents } from './nativeComposer'
import { bindNativePushRouting } from './nativePush'
import type {
  CapacitorAppPlugin,
  CapacitorKeyboardPlugin,
  CapacitorNetworkPlugin,
  CapacitorSplashScreenPlugin,
  CapacitorStatusBarPlugin,
} from './types'

export interface NativeBootstrapDeps {
  authStore: AuthStore
  settingsStore: SettingsStore
  navigate: (url: string) => void
  canGoBack: () => boolean
  goBack: () => void
}

let networkType = 'unknown'

/** Current native connection type (`wifi` | `cellular` | `none` | `unknown`). */
export function nativeConnectionType(): string {
  return networkType
}

function parseAppPath(rawUrl: string): string | null {
  try {
    const url = new URL(rawUrl)
    // Custom scheme: echochat://chat/123 -> /chat/123
    if (url.protocol === 'echochat:') {
      const joined = `/${url.host}${url.pathname}`.replace(/\/+/g, '/')
      return `${joined}${url.search}`
    }
    if (url.protocol === 'https:' || url.protocol === 'http:') {
      return `${url.pathname}${url.search}`
    }
  } catch {
    return null
  }
  return null
}

function syncStatusBar(): void {
  const root = document.documentElement
  const isNight = root.getAttribute('data-tg-theme') === 'night'
  const bg = getComputedStyle(root).getPropertyValue('--tg-bg').trim() || (isNight ? '#181818' : '#ffffff')
  root.style.backgroundColor = bg
  void syncNativeWindowTheme(bg, isNight)
  const statusBar = getNativePlugin<CapacitorStatusBarPlugin>('StatusBar')
  if (!statusBar) return
  // Style.Dark = light icons on dark bg; Style.Light = dark icons on light bg.
  void statusBar.setStyle({ style: isNight ? 'DARK' : 'LIGHT' }).catch(() => undefined)
  if (nativePlatform() === 'android') {
    void statusBar.setOverlaysWebView({ overlay: true }).catch(() => undefined)
    if (bg) void statusBar.setBackgroundColor({ color: bg }).catch(() => undefined)
  }
}

function bindThemeStatusBar(settingsStore: SettingsStore): void {
  syncStatusBar()
  settingsStore.subscribe(syncStatusBar)
  const observer = new MutationObserver(syncStatusBar)
  observer.observe(document.documentElement, { attributes: true, attributeFilter: ['data-tg-theme'] })
}

function bindKeyboard(): void {
  const root = document.documentElement
  const applyMetrics = (keyboardOpen: boolean, keyboardHeight: number, composerHeight?: number) => {
    if (keyboardOpen) {
      root.setAttribute('data-keyboard-open', 'true')
      if (keyboardHeight > 0) {
        root.style.setProperty('--tg-keyboard-height', `${Math.round(keyboardHeight)}px`)
      }
    } else {
      root.removeAttribute('data-keyboard-open')
      root.style.removeProperty('--tg-keyboard-height')
    }
    if (composerHeight !== undefined) {
      if (composerHeight > 0) {
        root.style.setProperty('--tg-native-composer-height', `${Math.round(composerHeight)}px`)
      } else {
        root.style.removeProperty('--tg-native-composer-height')
      }
    }
  }

  // Primary source: frame-accurate metrics from native iOS EchoRootViewController / Android MainActivity.
  subscribeNativeComposerEvents({
    onHeightChange: ({ height, keyboardHeight, keyboardOpen }) => {
      applyMetrics(keyboardOpen, keyboardHeight, height)
    },
  })

  // Fallback for platforms/versions where Keyboard plugin fires independently.
  const keyboard = getNativePlugin<CapacitorKeyboardPlugin>('Keyboard')
  if (!keyboard) return
  const onShow = (info: { keyboardHeight: number }) => applyMetrics(true, info.keyboardHeight)
  const onHide = () => applyMetrics(false, 0)
  void keyboard.addListener('keyboardWillShow', onShow)
  void keyboard.addListener('keyboardDidShow', onShow)
  void keyboard.addListener('keyboardWillHide', onHide)
  void keyboard.addListener('keyboardDidHide', onHide)
}

function bindSecureSessionMirror(authStore: AuthStore): void {
  // Hydrate from Keychain/Keystore if iOS/Android evicted localStorage under storage pressure.
  if (!authStore.getState().session) {
    void getSecureItem(SESSION_STORAGE_KEY).then((raw) => {
      if (!raw || authStore.getState().session) return
      try {
        const parsed = JSON.parse(raw) as { token?: string; user?: unknown }
        if (parsed?.token && parsed.user) {
          browserStorage.setItem(SESSION_STORAGE_KEY, raw)
          authStore.getState().setSession(parsed as never)
          void revalidateSession({ client: apiClient, storage: browserStorage, store: authStore })
        }
      } catch {
        void removeSecureItem(SESSION_STORAGE_KEY)
      }
    })
  }
  authStore.subscribe((state) => {
    if (state.session) {
      void setSecureItem(SESSION_STORAGE_KEY, JSON.stringify(state.session))
    } else {
      void removeSecureItem(SESSION_STORAGE_KEY)
    }
  })
}

function bindAppEvents(deps: NativeBootstrapDeps): void {
  const app = getNativePlugin<CapacitorAppPlugin>('App')
  if (!app) return
  void app.addListener('appStateChange', ({ isActive }) => {
    if (isActive) {
      window.dispatchEvent(new CustomEvent('tg:native-resume'))
      void revalidateSession({ client: apiClient, storage: browserStorage, store: deps.authStore })
    } else {
      window.dispatchEvent(new Event('pagehide'))
    }
  })
  void app.addListener('appUrlOpen', ({ url }) => {
    const target = parseAppPath(url)
    if (target) deps.navigate(target)
  })
  void app.getLaunchUrl().then((res) => {
    const target = res?.url ? parseAppPath(res.url) : null
    if (target && target !== '/' && target !== window.location.pathname) deps.navigate(target)
  })
  void app.addListener('backButton', ({ canGoBack }) => {
    // Give topmost modal / viewer / sheet / menu a chance to close via Escape first.
    const esc = new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true })
    window.dispatchEvent(esc)
    if (esc.defaultPrevented) return
    if (deps.canGoBack() || canGoBack) {
      deps.goBack()
    } else {
      void app.minimizeApp().catch(() => undefined)
    }
  })
}

function bindNetwork(): void {
  const network = getNativePlugin<CapacitorNetworkPlugin>('Network')
  if (!network) return
  const apply = (status: { connected: boolean; connectionType: string }) => {
    const prev = networkType
    networkType = status.connectionType
    document.documentElement.setAttribute('data-tg-network', status.connected ? status.connectionType : 'offline')
    if (status.connected && prev === 'none') {
      window.dispatchEvent(new CustomEvent('tg:native-resume'))
    }
  }
  void network
    .getStatus()
    .then(apply)
    .catch(() => undefined)
  void network.addListener('networkStatusChange', apply)
}

export function bootstrapNativeApp(deps: NativeBootstrapDeps): void {
  document.documentElement.setAttribute('data-tg-native', nativePlatform())
  bindThemeStatusBar(deps.settingsStore)
  bindKeyboard()
  bindSecureSessionMirror(deps.authStore)
  bindAppEvents(deps)
  bindNetwork()
  bindNativePushRouting(deps.navigate, deps.authStore)
  // Hide native splash smoothly only after React has painted two frames (prevents white/navy flash).
  requestAnimationFrame(() => {
    requestAnimationFrame(() => {
      void getNativePlugin<CapacitorSplashScreenPlugin>('SplashScreen')
        ?.hide({ fadeOutDuration: 180 })
        .catch(() => undefined)
    })
  })
}
