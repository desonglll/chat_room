/**
 * Browser Notification + Web Audio sound + App Badge engine (OP-203).
 * Provides live desktop/mobile tab notifications when `/ws/account` receives a message,
 * respecting `settingsStore.notificationDetailLevel` (`full` / `sender_only` / `minimal`),
 * per-chat mute/lock state, and visibility. Dynamically imported so it adds 0 B to first paint.
 */
import type { AccountMessageEvent, NotificationDetailLevel } from '@tg/core'
import { chatListStore, isConversationMuted, settingsStore } from '@tg/core'
import { isNativeApp } from '../../app/native/detect'
import { awaitRegistration } from '../../app/pwa'
import { t } from '../../i18n/index'

let audioCtx: AudioContext | null = null

export function playNotificationTone(sound = 'default'): void {
  if (sound === 'none' || typeof window === 'undefined') return
  const Ctor =
    window.AudioContext || (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext
  if (!Ctor) return
  try {
    audioCtx = audioCtx ?? new Ctor()
    if (audioCtx.state === 'suspended') void audioCtx.resume()
    const now = audioCtx.currentTime
    const osc = audioCtx.createOscillator()
    const gain = audioCtx.createGain()
    const freqMap: Record<string, [number, number]> = {
      default: [660, 880],
      note: [523, 659],
      chime: [784, 1046],
      pop: [440, 587],
      bell: [880, 1175],
    }
    const [f1, f2] = freqMap[sound] ?? freqMap.default!
    osc.type = 'sine'
    osc.frequency.setValueAtTime(f1, now)
    osc.frequency.exponentialRampToValueAtTime(f2, now + 0.08)
    gain.gain.setValueAtTime(0.001, now)
    gain.gain.exponentialRampToValueAtTime(0.08, now + 0.02)
    gain.gain.exponentialRampToValueAtTime(0.0001, now + 0.18)
    osc.connect(gain)
    gain.connect(audioCtx.destination)
    osc.start(now)
    osc.stop(now + 0.2)
  } catch {
    // Autoplay policies may block audio before first gesture; ignore quietly.
  }
}

function formatMessageNotification(
  event: AccountMessageEvent,
  level: NotificationDetailLevel,
): { title: string; body: string } {
  const isDirect = event.conversation_kind === 'direct'
  const sender = event.sender || 'Echo Gate'
  const header = event.conversation_title || sender
  if (level === 'minimal') {
    return { title: 'Echo Gate', body: t('w.push.newMessageBody') }
  }
  if (level === 'sender_only') {
    return { title: header, body: t('w.push.newMessageBody') }
  }
  const summary =
    event.content.trim() ||
    (event.attachment_file_name ? `[${event.attachment_file_name}]` : t('w.push.newMessageBody'))
  return {
    title: header,
    body: isDirect ? summary : `${sender}: ${summary}`,
  }
}

async function showOsNotification(
  title: string,
  body: string,
  url: string,
  tag: string,
  silent = false,
): Promise<boolean> {
  if (isNativeApp()) {
    const { showNativeLocalNotification } = await import('../../app/native/nativePush')
    return showNativeLocalNotification({ title, body, url, tag, silent })
  }
  if (typeof Notification === 'undefined' || Notification.permission !== 'granted') return false
  const options: NotificationOptions = {
    body,
    tag,
    icon: '/pwa-192.png',
    badge: '/pwa-192.png',
    data: { url },
  }
  const reg = await awaitRegistration(800)
  if (reg?.showNotification) {
    await reg.showNotification(title, options)
    return true
  }
  try {
    const n = new Notification(title, options)
    n.onclick = () => {
      window.focus()
      if (url.startsWith('/')) window.dispatchEvent(new CustomEvent('tg:navigate', { detail: url }))
      n.close()
    }
    return true
  } catch {
    return false
  }
}

export function notifyIncomingMessage(
  event: AccountMessageEvent,
  activeChatId: string,
  currentUserId: string,
  nowMs: number,
): void {
  if (typeof document === 'undefined') return
  if (event.sender_id && event.sender_id === currentUserId) return
  const settings = settingsStore.getState()
  if (!settings.notificationsEnabled) return
  const conversation = chatListStore.getState().conversations.find((c) => c.room_id === event.room_id)
  if (conversation?.is_locked) return
  if (conversation && isConversationMuted(conversation, nowMs)) return
  const viewingSameChat = document.visibilityState === 'visible' && activeChatId === event.room_id
  if (viewingSameChat) return

  const { title, body } = formatMessageNotification(event, settings.notificationDetailLevel)
  const url = `/chat/${event.room_id}?message=${event.message_id}`
  if (!isNativeApp()) {
    playNotificationTone('default')
  }
  void showOsNotification(title, body, url, `chat:${event.room_id}`)
}

export async function sendLocalTestNotification(level: NotificationDetailLevel): Promise<boolean> {
  const title = level === 'minimal' ? 'Echo Gate' : t('w.push.testTitle')
  const body =
    level === 'full'
      ? t('w.push.testBodyFull')
      : level === 'sender_only'
        ? t('w.push.newMessageBody')
        : t('w.push.newMessageBody')
  if (isNativeApp()) {
    const { sendNativeLocalTestNotification } = await import('../../app/native/nativePush')
    return sendNativeLocalTestNotification(title, body)
  }
  if (typeof Notification === 'undefined') return false
  if (Notification.permission === 'default') {
    const permission = await Notification.requestPermission()
    if (permission !== 'granted') return false
  }
  if (Notification.permission !== 'granted') return false
  playNotificationTone('chime')
  return showOsNotification(title, body, '/', 'test:local')
}

export function syncAppBadge(): void {
  const conversations = chatListStore.getState().conversations
  const total = conversations.reduce((sum, item) => sum + (item.is_locked ? 0 : item.unread_count), 0)
  if (typeof window !== 'undefined' && 'Capacitor' in window) {
    void import('../../app/native/echoNative').then(({ setNativeBadgeCount }) => void setNativeBadgeCount(total))
    return
  }
  if (typeof navigator === 'undefined') return
  const nav = navigator as Navigator & {
    setAppBadge?: (count?: number) => Promise<void>
    clearAppBadge?: () => Promise<void>
  }
  if (!nav.setAppBadge && !nav.clearAppBadge) return
  if (total > 0) void nav.setAppBadge?.(total).catch(() => undefined)
  else void nav.clearAppBadge?.().catch(() => undefined)
}
