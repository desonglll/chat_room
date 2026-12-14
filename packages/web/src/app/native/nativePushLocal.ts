/**
 * Native local alert posting & Android background WebSocket push keepalive sync.
 */
import type { AuthStore } from '@tg/core'
import { authStore, settingsStore, uiStore } from '@tg/core'
import { publicOrigin } from '../origin'
import { getNativePlugin, nativePlatform } from './detect'
import { showNativeStrongNotification, syncNativeBackgroundPush } from './echoNative'
import type { CapacitorLocalNotificationsPlugin } from './types'

let nextLocalId = Math.floor(Date.now() % 1_000_000) + 100

export async function requestNativeLocalNotificationPermission(): Promise<boolean> {
  const local = getNativePlugin<CapacitorLocalNotificationsPlugin>('LocalNotifications')
  if (!local) return false
  const current = await local.checkPermissions().catch(() => ({ display: 'denied' as const }))
  if (current.display === 'granted') return true
  if (current.display === 'denied') return false
  const asked = await local.requestPermissions().catch(() => ({ display: 'denied' as const }))
  return asked.display === 'granted'
}

export async function showNativeLocalNotification(options: {
  title: string
  body: string
  url: string
  tag: string
  silent?: boolean
}): Promise<boolean> {
  const shownNatively = await showNativeStrongNotification(options)
  if (shownNatively) return true
  const local = getNativePlugin<CapacitorLocalNotificationsPlugin>('LocalNotifications')
  if (!local) return false
  const perm = await local.checkPermissions().catch(() => ({ display: 'denied' as const }))
  if (perm.display !== 'granted') return false
  const id = (nextLocalId = (nextLocalId % 2_000_000_000) + 1)
  try {
    await local.schedule({
      notifications: [
        {
          id,
          title: options.title,
          body: options.body,
          channelId: options.silent ? 'messages_silent_v2' : 'messages_urgent_v2',
          threadIdentifier: options.tag,
          group: options.tag,
          smallIcon: 'ic_stat_echo',
          ...(options.silent ? {} : { sound: 'default' }),
          extra: { url: options.url, tag: options.tag },
        },
      ],
    })
    return true
  } catch {
    return false
  }
}

export async function sendNativeLocalTestNotification(title: string, body: string): Promise<boolean> {
  const granted = await requestNativeLocalNotificationPermission()
  if (!granted) return false
  return showNativeLocalNotification({ title, body, url: '/', tag: 'test:local', silent: false })
}

export function syncBackgroundKeepalive(store: AuthStore = authStore): void {
  if (nativePlatform() !== 'android') return
  const session = store.getState().session
  const settings = settingsStore.getState()
  const activeChatId = uiStore.getState().activeChatId
  void syncNativeBackgroundPush({
    enabled: Boolean(session?.token) && settings.notificationsEnabled,
    apiBaseUrl: publicOrigin(),
    authToken: session?.token ?? '',
    userId: session?.user.id ?? '',
    detailLevel: settings.notificationDetailLevel,
    activeChatId: activeChatId ?? '',
  })
}
