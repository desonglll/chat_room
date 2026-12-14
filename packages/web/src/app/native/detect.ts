/**
 * Zero-dependency runtime probe for Capacitor native shells.
 * Kept tiny (< 100 bytes gzip) so web browsers pay virtually nothing in the initial bundle.
 */
export type NativePlatform = 'ios' | 'android' | 'web'

interface CapacitorGlobal {
  isNativePlatform?: () => boolean
  getPlatform?: () => string
  Plugins?: Record<string, unknown>
}

function capacitorGlobal(): CapacitorGlobal | null {
  if (typeof window === 'undefined') return null
  return (window as unknown as { Capacitor?: CapacitorGlobal }).Capacitor ?? null
}

/** True only when executing inside an iOS or Android Capacitor native WebView. */
export function isNativeApp(): boolean {
  return Boolean(capacitorGlobal()?.isNativePlatform?.())
}

export function nativePlatform(): NativePlatform {
  const platform = capacitorGlobal()?.getPlatform?.()
  if (platform === 'ios' || platform === 'android') return platform
  return 'web'
}

/** Retrieve a natively registered Capacitor plugin proxy without bundling its JS package. */
export function getNativePlugin<T>(name: string): T | null {
  if (!isNativeApp()) return null
  const plugin = capacitorGlobal()?.Plugins?.[name]
  return (plugin as T | undefined) ?? null
}
