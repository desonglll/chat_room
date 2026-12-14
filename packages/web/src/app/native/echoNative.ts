/** Typed facade over the custom native Swift/Kotlin `EchoNative` plugin. */
import { getNativePlugin } from './detect'
import type { EchoNativePlugin } from './types'

const plugin = () => getNativePlugin<EchoNativePlugin>('EchoNative')

export async function getSecureItem(key: string): Promise<string | null> {
  const native = plugin()
  if (!native) return null
  try {
    const res = await native.getSecureItem({ key })
    return res.value ?? null
  } catch {
    return null
  }
}

export async function setSecureItem(key: string, value: string): Promise<void> {
  const native = plugin()
  if (!native) return
  try {
    await native.setSecureItem({ key, value })
  } catch {
    // Non-fatal: localStorage copy remains active.
  }
}

export async function removeSecureItem(key: string): Promise<void> {
  const native = plugin()
  if (!native) return
  try {
    await native.removeSecureItem({ key })
  } catch {
    // Non-fatal cleanup.
  }
}

export async function setNativeBadgeCount(count: number): Promise<boolean> {
  const native = plugin()
  if (!native) return false
  try {
    await native.setBadgeCount({ count: Math.max(0, Math.floor(count)) })
    return true
  } catch {
    return false
  }
}

export async function clearNativeChatNotifications(tag?: string): Promise<void> {
  const native = plugin()
  if (!native) return
  try {
    await native.clearChatNotifications(tag ? { tag } : {})
  } catch {
    // Ignore when notification permission was not granted.
  }
}

export async function setNativePrivacyScreen(enabled: boolean): Promise<void> {
  const native = plugin()
  if (!native) return
  try {
    await native.setPrivacyScreen({ enabled })
  } catch {
    // Ignore unsupported platform states.
  }
}

export async function configureNativeAudioSession(mode: 'playback' | 'record'): Promise<void> {
  const native = plugin()
  if (!native) return
  try {
    await native.configureAudioSession({ mode })
  } catch {
    // Ignore on platforms where audio routing is automatic.
  }
}

export async function showNativeStrongNotification(options: {
  title: string
  body: string
  url: string
  tag: string
  messageId?: string
  silent?: boolean
}): Promise<boolean> {
  const native = plugin()
  if (!native?.showStrongNotification) return false
  try {
    const res = await native.showStrongNotification(options)
    return Boolean(res?.shown)
  } catch {
    return false
  }
}

export async function syncNativeBackgroundPush(options: {
  enabled: boolean
  apiBaseUrl: string
  authToken: string
  userId: string
  detailLevel: string
  activeChatId: string
}): Promise<void> {
  const native = plugin()
  if (!native?.syncBackgroundPush) return
  try {
    await native.syncBackgroundPush(options)
  } catch {
    // Non-fatal on platforms without native background keepalive service.
  }
}

export async function syncNativeWindowTheme(bg: string, isDark: boolean): Promise<void> {
  const native = plugin()
  if (!native?.syncNativeTheme) return
  try {
    await native.syncNativeTheme({ bg, isDark })
  } catch {
    // Ignore on platforms where window theme sync is automatic.
  }
}

export async function requestNativeBatteryExemption(): Promise<boolean> {
  const native = plugin()
  if (!native?.requestBatteryOptimizationExemption) return false
  try {
    const res = await native.requestBatteryOptimizationExemption()
    return Boolean(res?.ignoring)
  } catch {
    return false
  }
}
