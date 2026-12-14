/**
 * Native-first media/file save, share sheet, and external browser helpers with Web fallbacks.
 */
import { authStore, selectToken } from '@tg/core'
import { resolveServerUrl } from '../origin'
import { getNativePlugin, isNativeApp } from './detect'
import type { CapacitorBrowserPlugin, CapacitorSharePlugin, EchoNativePlugin } from './types'

export interface SaveMediaInput {
  url: string
  fileName: string
  mimeType?: string
  mediaKind?: 'image' | 'video' | 'file'
}

/** Save an image/video to the device gallery or share/open an arbitrary file natively. */
export async function saveOrDownloadFile(input: SaveMediaInput): Promise<boolean> {
  const resolvedUrl = resolveServerUrl(input.url)
  const native = getNativePlugin<EchoNativePlugin>('EchoNative')
  if (native) {
    const authToken = selectToken(authStore.getState()) || undefined
    const isGalleryMedia =
      input.mediaKind === 'image' ||
      input.mediaKind === 'video' ||
      Boolean(input.mimeType && (input.mimeType.startsWith('image/') || input.mimeType.startsWith('video/')))
    try {
      if (isGalleryMedia) {
        const res = await native.saveMediaToGallery({
          url: resolvedUrl,
          fileName: input.fileName,
          ...(input.mimeType ? { mimeType: input.mimeType } : {}),
          ...(authToken ? { authToken } : {}),
        })
        if (res.saved) return true
      }
      const res = await native.saveAndOpenFile({
        url: resolvedUrl,
        fileName: input.fileName || 'attachment',
        ...(input.mimeType ? { mimeType: input.mimeType } : {}),
        ...(authToken ? { authToken } : {}),
      })
      return res.shared
    } catch {
      return false
    }
  }

  // Web fallback: trigger a synthetic anchor download.
  if (typeof document === 'undefined') return false
  const anchor = document.createElement('a')
  anchor.href = resolvedUrl
  anchor.download = input.fileName || ''
  anchor.rel = 'noopener noreferrer'
  document.body.appendChild(anchor)
  anchor.click()
  anchor.remove()
  return true
}

/** Share a link/text via the native OS share sheet when available, else Web Share API. */
export async function shareContent(options: { title?: string; text?: string; url?: string }): Promise<boolean> {
  const nativeShare = getNativePlugin<CapacitorSharePlugin>('Share')
  if (nativeShare) {
    try {
      await nativeShare.share(options)
      return true
    } catch {
      return false
    }
  }
  if (typeof navigator !== 'undefined' && typeof navigator.share === 'function') {
    try {
      await navigator.share(options)
      return true
    } catch {
      return false
    }
  }
  return false
}

/** Open an external HTTP(S) URL in SFSafariViewController / Chrome Custom Tabs on native. */
export async function openExternalUrl(url: string): Promise<boolean> {
  if (!url || (!url.startsWith('http://') && !url.startsWith('https://'))) return false
  const browser = getNativePlugin<CapacitorBrowserPlugin>('Browser')
  if (browser && isNativeApp()) {
    try {
      await browser.open({ url, presentationStyle: 'fullscreen' })
      return true
    } catch {
      // Fall through to window.open.
    }
  }
  if (typeof window !== 'undefined') {
    window.open(url, '_blank', 'noopener,noreferrer')
    return true
  }
  return false
}
