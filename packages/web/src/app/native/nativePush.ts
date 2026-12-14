/**
 * Native APNs (iOS), FCM (Android), and LocalNotifications bridge:
 * - Remote push subscription, detail-level sync, and auto token refresh on login/resume
 * - Foreground / live WebSocket OS banners via `@capacitor/local-notifications`
 * - Tap-to-open-chat routing for both remote and local notifications
 */
import type { AuthStore, NotificationDetailLevel } from '@tg/core'
import { authStore, selectToken, settingsStore, uiStore } from '@tg/core'
import { apiClient } from '../client'
import { publicOrigin } from '../origin'
import { browserStorage } from '../platform'
import { getNativePlugin, nativePlatform } from './detect'
import { clearNativeChatNotifications, syncNativeBackgroundPush } from './echoNative'
import {
  requestNativeLocalNotificationPermission,
  sendNativeLocalTestNotification,
  showNativeLocalNotification,
  syncBackgroundKeepalive,
} from './nativePushLocal'

export {
  requestNativeLocalNotificationPermission,
  sendNativeLocalTestNotification,
  showNativeLocalNotification,
}
import type { CapacitorLocalNotificationsPlugin, CapacitorPushPlugin } from './types'
import type { PushState, PushStatusSnapshot } from '../../features/pwa/webPush'

const DEVICE_TOKEN_KEY = 'tg.native_push_token.v1'
const PROMPTED_KEY = 'tg.native_notify_prompted.v1'

type NativeTransport = 'apns' | 'fcm'

let syncInFlight = false

function currentTransport(): NativeTransport | null {
  const platform = nativePlatform()
  if (platform === 'ios') return 'apns'
  if (platform === 'android') return 'fcm'
  return null
}

function readStoredToken(): string {
  return browserStorage.getItem(DEVICE_TOKEN_KEY) ?? ''
}

function writeStoredToken(token: string): void {
  if (token) browserStorage.setItem(DEVICE_TOKEN_KEY, token)
  else browserStorage.removeItem(DEVICE_TOKEN_KEY)
}

function persistLocalDetailLevel(level: NotificationDetailLevel): void {
  settingsStore.getState().update({ notificationDetailLevel: level, notificationDetails: level === 'full' })
  settingsStore.getState().persist(browserStorage)
}

async function serverSupportsTransport(transport: NativeTransport): Promise<boolean> {
  const cfg = await apiClient
    .json<{ enabled: boolean; fcm_enabled?: boolean; apns_enabled?: boolean }>('GET', '/api/push/config')
    .catch(() => null)
  if (!cfg) return false
  return transport === 'apns' ? Boolean(cfg.apns_enabled) : Boolean(cfg.fcm_enabled)
}

function requestOsPushToken(push: CapacitorPushPlugin, timeoutMs = 10_000): Promise<string> {
  return new Promise((resolve, reject) => {
    let settled = false
    const cleanups: Array<() => void> = []
    const finish = (ok: boolean, value: string) => {
      if (settled) return
      settled = true
      window.clearTimeout(timer)
      for (const fn of cleanups) fn()
      if (ok) resolve(value)
      else reject(new Error(value))
    }
    const timer = window.setTimeout(() => finish(false, 'Push token registration timed out'), timeoutMs)
    void Promise.all([
      push.addListener('registration', (ev) => finish(true, ev.value)),
      push.addListener('registrationError', (ev) => finish(false, ev.error || 'Registration error')),
    ]).then(([okHandle, errHandle]) => {
      if (settled) {
        void okHandle.remove()
        void errHandle.remove()
        return
      }
      cleanups.push(
        () => void okHandle.remove(),
        () => void errHandle.remove(),
      )
      void push.register().catch((err: unknown) => finish(false, String(err)))
    })
  })
}

export async function nativePushStatus(): Promise<PushStatusSnapshot> {
  const fallbackLevel = settingsStore.getState().notificationDetailLevel
  const transport = currentTransport()
  const push = getNativePlugin<CapacitorPushPlugin>('PushNotifications')
  if (!transport || !push) {
    return { state: 'unsupported', detailLevel: fallbackLevel, browserPermission: 'unsupported' }
  }
  const perm = await push.checkPermissions().catch(() => ({ receive: 'denied' as const }))
  const browserPermission: NotificationPermission =
    perm.receive === 'granted' ? 'granted' : perm.receive === 'denied' ? 'denied' : 'default'
  if (perm.receive === 'denied') {
    return { state: 'denied', detailLevel: fallbackLevel, browserPermission }
  }
  if (!(await serverSupportsTransport(transport))) {
    return { state: 'unavailable', detailLevel: fallbackLevel, browserPermission }
  }
  const deviceToken = readStoredToken()
  if (!deviceToken) {
    return { state: 'off', detailLevel: fallbackLevel, browserPermission }
  }
  const authToken = selectToken(authStore.getState())
  if (authToken) {
    const inspected = await apiClient
      .json<{
        subscribed: boolean
        detail_level: NotificationDetailLevel | null
      }>('POST', '/api/push/native/subscriptions/inspect', {
        token: authToken,
        body: { transport, token: deviceToken },
      })
      .catch(() => null)
    if (inspected?.subscribed && inspected.detail_level) {
      persistLocalDetailLevel(inspected.detail_level)
      return { state: 'on', detailLevel: inspected.detail_level, browserPermission }
    }
    if (inspected && !inspected.subscribed) {
      return { state: 'off', detailLevel: fallbackLevel, browserPermission }
    }
  }
  return { state: 'on', detailLevel: fallbackLevel, browserPermission }
}

export async function enableNativePush(level: NotificationDetailLevel): Promise<PushState> {
  const transport = currentTransport()
  const push = getNativePlugin<CapacitorPushPlugin>('PushNotifications')
  if (!transport || !push) return 'unsupported'
  if (!(await serverSupportsTransport(transport))) return 'unavailable'
  const perm = await push.requestPermissions()
  if (perm.receive === 'denied') return 'denied'
  if (perm.receive !== 'granted') return 'off'
  const deviceToken = await requestOsPushToken(push)
  const authToken = selectToken(authStore.getState())
  if (!authToken) return 'off'
  await apiClient.json('POST', '/api/push/native/subscriptions', {
    token: authToken,
    body: { transport, token: deviceToken, platform: nativePlatform(), detail_level: level },
  })
  writeStoredToken(deviceToken)
  persistLocalDetailLevel(level)
  return 'on'
}

export async function updateNativePushDetailLevel(level: NotificationDetailLevel): Promise<void> {
  persistLocalDetailLevel(level)
  syncBackgroundKeepalive(authStore)
  const transport = currentTransport()
  const deviceToken = readStoredToken()
  const authToken = selectToken(authStore.getState())
  if (!transport || !deviceToken || !authToken) return
  await apiClient
    .json('PATCH', '/api/push/native/subscriptions', {
      token: authToken,
      body: { transport, token: deviceToken, detail_level: level },
    })
    .catch(() => undefined)
}

export async function disableNativePush(explicitToken?: string): Promise<PushState> {
  void syncNativeBackgroundPush({
    enabled: false,
    apiBaseUrl: publicOrigin(),
    authToken: '',
    userId: '',
    detailLevel: settingsStore.getState().notificationDetailLevel,
    activeChatId: '',
  })
  const transport = currentTransport()
  const deviceToken = readStoredToken()
  const authToken = explicitToken || selectToken(authStore.getState())
  if (transport && deviceToken && authToken) {
    await apiClient
      .request('DELETE', '/api/push/native/subscriptions', {
        token: authToken,
        body: { transport, token: deviceToken },
      })
      .catch(() => undefined)
  }
  const push = getNativePlugin<CapacitorPushPlugin>('PushNotifications')
  await push?.unregister().catch(() => undefined)
  writeStoredToken('')
  return 'off'
}

export async function sendNativeTestPush(): Promise<{ sent: number; failed: number; expired: number } | null> {
  const transport = currentTransport()
  const deviceToken = readStoredToken()
  const authToken = selectToken(authStore.getState())
  if (!authToken) return null
  const endpoint = transport && deviceToken ? `${transport}:${deviceToken}` : undefined
  return apiClient
    .json<{ sent: number; failed: number; expired: number }>('POST', '/api/push/test', {
      token: authToken,
      body: endpoint ? { endpoint } : {},
    })
    .catch(() => null)
}

async function uploadNativeToken(
  authToken: string,
  transport: NativeTransport,
  deviceToken: string,
  detailLevel: NotificationDetailLevel,
): Promise<boolean> {
  try {
    await apiClient.json('POST', '/api/push/native/subscriptions', {
      token: authToken,
      body: {
        transport,
        token: deviceToken,
        platform: nativePlatform(),
        detail_level: detailLevel,
      },
    })
    writeStoredToken(deviceToken)
    return true
  } catch {
    return false
  }
}

/**
 * Automatically requests OS notification permission when needed, keeps the Android
 * native background keepalive service synced (zero-FCM fallback for mainland CN / OEM
 * devices), and keeps APNs/FCM tokens registered & refreshed.
 */
export async function syncNativePushRegistration(store: AuthStore): Promise<void> {
  syncBackgroundKeepalive(store)
  if (syncInFlight) return
  const authToken = selectToken(store.getState())
  const transport = currentTransport()
  if (!authToken || !transport) return
  syncInFlight = true
  try {
    const settings = settingsStore.getState()
    const push = getNativePlugin<CapacitorPushPlugin>('PushNotifications')
    if (settings.notificationsEnabled) {
      let granted = false
      if (push) {
        const perm = await push.checkPermissions().catch(() => ({ receive: 'denied' as const }))
        if (perm.receive === 'granted') {
          granted = true
        } else if (perm.receive !== 'denied' && !browserStorage.getItem(PROMPTED_KEY)) {
          browserStorage.setItem(PROMPTED_KEY, '1')
          const asked = await push.requestPermissions().catch(() => ({ receive: 'denied' as const }))
          granted = asked.receive === 'granted'
        }
      }
      if (!granted) {
        await requestNativeLocalNotificationPermission()
      }
    }
    if (!push || !(await serverSupportsTransport(transport))) return
    const perm = await push.checkPermissions().catch(() => ({ receive: 'denied' as const }))
    if (perm.receive !== 'granted') return
    const deviceToken = await requestOsPushToken(push, 8_000).catch(() => '')
    if (!deviceToken) return
    await uploadNativeToken(authToken, transport, deviceToken, settings.notificationDetailLevel)
  } finally {
    syncInFlight = false
  }
}

/** Attach OS notification tap routing (remote + local), token rotation, and background service sync. */
export function bindNativePushRouting(navigate: (url: string) => void, store: AuthStore = authStore): void {
  const push = getNativePlugin<CapacitorPushPlugin>('PushNotifications')
  if (push) {
    void push.addListener('registration', ({ value }) => {
      const authToken = selectToken(store.getState())
      const transport = currentTransport()
      if (!authToken || !transport || !value) return
      void uploadNativeToken(authToken, transport, value, settingsStore.getState().notificationDetailLevel)
    })
    void push.addListener('pushNotificationActionPerformed', (action) => {
      const url = action.notification?.data?.url
      if (typeof url === 'string' && url.startsWith('/')) navigate(url)
    })
    void push.addListener('pushNotificationReceived', (notification) => {
      const tag = notification.data?.tag
      const activeChatId = uiStore.getState().activeChatId
      if (tag && activeChatId && tag === `chat:${activeChatId}`) {
        void clearNativeChatNotifications(tag)
      }
    })
  }

  const local = getNativePlugin<CapacitorLocalNotificationsPlugin>('LocalNotifications')
  if (local) {
    void local.addListener('localNotificationActionPerformed', (action) => {
      const url = action.notification?.extra?.url
      if (typeof url === 'string' && url.startsWith('/')) navigate(url)
    })
  }

  // Keep Android native background keepalive service synced with auth, settings, and active chat.
  syncBackgroundKeepalive(store)
  settingsStore.subscribe(() => syncBackgroundKeepalive(store))
  uiStore.subscribe(() => syncBackgroundKeepalive(store))

  // Auto-sync token on initial authenticated boot, on sign-in, and on foreground resume.
  if (selectToken(store.getState())) {
    void syncNativePushRegistration(store)
  }
  let lastUserId = store.getState().session?.user.id ?? ''
  store.subscribe((state) => {
    const nextUserId = state.session?.user.id ?? ''
    if (nextUserId && nextUserId !== lastUserId) {
      lastUserId = nextUserId
      void syncNativePushRegistration(store)
    } else if (!nextUserId) {
      lastUserId = ''
      syncBackgroundKeepalive(store)
    }
  })
  window.addEventListener('tg:native-resume', () => {
    void syncNativePushRegistration(store)
  })
}
