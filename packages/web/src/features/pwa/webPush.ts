/**
 * TG-601 / OP-203: this browser's Web Push subscription and detail-level sync.
 * Detects iOS Safari non-PWA mode, insecure HTTP contexts, SW readiness races,
 * and cleans up on sign-out so signed-out accounts never keep pushing to this device.
 */
import type { NotificationDetailLevel } from '@tg/core'
import { authStore, selectToken, settingsStore } from '@tg/core'
import { apiClient } from '../../app/client'
import { isNativeApp } from '../../app/native/detect'
import { browserStorage } from '../../app/platform'
import { awaitRegistration } from '../../app/pwa'

export type PushState = 'ios_needs_pwa' | 'insecure' | 'unsupported' | 'unavailable' | 'denied' | 'off' | 'on'

export interface PushStatusSnapshot {
  state: PushState
  detailLevel: NotificationDetailLevel
  browserPermission: NotificationPermission | 'unsupported'
}

function base64UrlToBytes(value: string): Uint8Array {
  const padded = `${value}${'='.repeat((4 - (value.length % 4)) % 4)}`.replace(/-/g, '+').replace(/_/g, '/')
  const binary = atob(padded)
  return Uint8Array.from(binary, (character) => character.charCodeAt(0))
}

const auth = () => {
  const token = selectToken(authStore.getState())
  return token ? { token } : {}
}

export function isIosDevice(): boolean {
  if (typeof navigator === 'undefined') return false
  return /iphone|ipad|ipod/i.test(navigator.userAgent)
}

export function isStandaloneDisplay(): boolean {
  if (typeof window === 'undefined') return false
  const nav = navigator as Navigator & { standalone?: boolean }
  return Boolean(nav.standalone) || window.matchMedia?.('(display-mode: standalone)').matches === true
}

async function vapidKey(): Promise<string | null> {
  const config = await apiClient.json<{ enabled: boolean; public_key: string | null }>('GET', '/api/push/config')
  return config.enabled ? config.public_key : null
}

function persistLocalDetailLevel(level: NotificationDetailLevel): void {
  settingsStore.getState().update({ notificationDetailLevel: level, notificationDetails: level === 'full' })
  settingsStore.getState().persist(browserStorage)
}

export async function pushState(): Promise<PushState> {
  return (await pushStatus()).state
}

export async function pushStatus(): Promise<PushStatusSnapshot> {
  if (isNativeApp()) return (await import('../../app/native/nativePush')).nativePushStatus()
  const fallbackLevel = settingsStore.getState().notificationDetailLevel
  const browserPermission: NotificationPermission | 'unsupported' =
    typeof Notification === 'undefined' ? 'unsupported' : Notification.permission

  if (typeof window !== 'undefined' && !window.isSecureContext) {
    return { state: 'insecure', detailLevel: fallbackLevel, browserPermission }
  }
  if (isIosDevice() && !isStandaloneDisplay()) {
    return { state: 'ios_needs_pwa', detailLevel: fallbackLevel, browserPermission }
  }
  const registration = await awaitRegistration()
  if (!registration || typeof Notification === 'undefined' || !('pushManager' in registration)) {
    return { state: 'unsupported', detailLevel: fallbackLevel, browserPermission }
  }
  if (Notification.permission === 'denied') {
    return { state: 'denied', detailLevel: fallbackLevel, browserPermission }
  }
  if (!(await vapidKey().catch(() => null))) {
    return { state: 'unavailable', detailLevel: fallbackLevel, browserPermission }
  }
  const sub = await registration.pushManager.getSubscription()
  if (!sub) {
    return { state: 'off', detailLevel: fallbackLevel, browserPermission }
  }
  const token = selectToken(authStore.getState())
  if (token) {
    const inspected = await apiClient
      .json<{
        subscribed: boolean
        detail_level: NotificationDetailLevel | null
      }>('POST', '/api/push/subscriptions/inspect', { token, body: { endpoint: sub.endpoint } })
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

export async function enablePush(detailLevel: NotificationDetailLevel | boolean): Promise<PushState> {
  const level: NotificationDetailLevel =
    typeof detailLevel === 'boolean' ? (detailLevel ? 'full' : 'minimal') : detailLevel
  if (isNativeApp()) return (await import('../../app/native/nativePush')).enableNativePush(level)
  const registration = await awaitRegistration()
  const key = await vapidKey()
  if (!registration || !key) return 'unavailable'
  const permission = await Notification.requestPermission()
  if (permission === 'denied') return 'denied'
  if (permission !== 'granted') return 'off'
  const existing = await registration.pushManager.getSubscription()
  const subscription =
    existing ??
    (await registration.pushManager.subscribe({
      userVisibleOnly: true,
      applicationServerKey: base64UrlToBytes(key) as BufferSource,
    }))
  const json = subscription.toJSON()
  await apiClient.json('POST', '/api/push/subscriptions', {
    ...auth(),
    body: {
      endpoint: json.endpoint,
      keys: json.keys,
      show_details: level === 'full',
      detail_level: level,
    },
  })
  persistLocalDetailLevel(level)
  return 'on'
}

export async function updatePushDetailLevel(level: NotificationDetailLevel): Promise<void> {
  if (isNativeApp()) return (await import('../../app/native/nativePush')).updateNativePushDetailLevel(level)
  persistLocalDetailLevel(level)
  const registration = await awaitRegistration(1000)
  const subscription = await registration?.pushManager.getSubscription().catch(() => null)
  const token = selectToken(authStore.getState())
  if (!subscription || !token) return
  await apiClient
    .json('PATCH', '/api/push/subscriptions', {
      token,
      body: { endpoint: subscription.endpoint, detail_level: level },
    })
    .catch(() => undefined)
}

export async function disablePush(explicitToken?: string): Promise<PushState> {
  if (isNativeApp()) return (await import('../../app/native/nativePush')).disableNativePush(explicitToken)
  const registration = await awaitRegistration(800)
  const subscription = await registration?.pushManager.getSubscription().catch(() => null)
  if (subscription) {
    const token = explicitToken || selectToken(authStore.getState())
    if (token) {
      await apiClient
        .request('DELETE', '/api/push/subscriptions', { token, body: { endpoint: subscription.endpoint } })
        .catch(() => undefined)
    }
    await subscription.unsubscribe().catch(() => undefined)
  }
  return 'off'
}

export async function sendServerTestPush(): Promise<{ sent: number; failed: number; expired: number } | null> {
  if (isNativeApp()) return (await import('../../app/native/nativePush')).sendNativeTestPush()
  const token = selectToken(authStore.getState())
  if (!token) return null
  const registration = await awaitRegistration(800)
  const subscription = await registration?.pushManager.getSubscription().catch(() => null)
  return apiClient
    .json<{ sent: number; failed: number; expired: number }>('POST', '/api/push/test', {
      token,
      body: subscription ? { endpoint: subscription.endpoint } : {},
    })
    .catch(() => null)
}

export { base64UrlToBytes }
