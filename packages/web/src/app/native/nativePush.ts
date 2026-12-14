/**
 * Native APNs (iOS) & FCM (Android) push registration and detail-level sync,
 * plugging into the same Settings → Notifications UX as Web Push.
 */
import type { NotificationDetailLevel } from '@tg/core'
import { authStore, selectToken, settingsStore } from '@tg/core'
import { apiClient } from '../client'
import { browserStorage } from '../platform'
import { getNativePlugin, nativePlatform } from './detect'
import type { CapacitorPushPlugin } from './types'
import type { PushState, PushStatusSnapshot } from '../../features/pwa/webPush'

const DEVICE_TOKEN_KEY = 'tg.native_push_token.v1'

type NativeTransport = 'apns' | 'fcm'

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

/** Attach OS notification tap routing so tapping a push opens the exact chat/message. */
export function bindNativePushRouting(navigate: (url: string) => void): void {
  const push = getNativePlugin<CapacitorPushPlugin>('PushNotifications')
  if (!push) return
  void push.addListener('pushNotificationActionPerformed', (action) => {
    const url = action.notification?.data?.url
    if (typeof url === 'string' && url.startsWith('/')) navigate(url)
  })
}
