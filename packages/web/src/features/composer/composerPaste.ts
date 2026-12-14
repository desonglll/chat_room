/**
 * Clipboard & pointer helpers for the composer: reliable screenshot/file extraction,
 * rich-text-vs-image disambiguation (Excel/Word/web tables put both text/plain and a
 * bitmap snapshot on the clipboard), MIME-based fallback filenames, and URL paste wrapping.
 */
const HTTP_URL = /^https?:\/\/\S+$/i

const MIME_EXT: Record<string, string> = {
  'image/jpeg': 'jpg',
  'image/png': 'png',
  'image/webp': 'webp',
  'image/gif': 'gif',
  'image/heic': 'heic',
  'video/mp4': 'mp4',
  'video/webm': 'webm',
  'application/pdf': 'pdf',
}

export function fallbackFileName(mimeType: string): string {
  const ext = MIME_EXT[mimeType.toLowerCase()]
  if (ext) return `${mimeType.startsWith('video/') ? 'video' : mimeType.startsWith('image/') ? 'image' : 'file'}.${ext}`
  return mimeType.startsWith('image/') ? 'image.png' : 'file.bin'
}

export function isTouchPhoneDevice(): boolean {
  return (
    typeof window !== 'undefined' &&
    typeof window.matchMedia === 'function' &&
    window.matchMedia('(pointer: coarse) and (hover: none)').matches
  )
}

export function isSingleHttpUrl(raw: string): boolean {
  const trimmed = raw.trim()
  return trimmed.length > 0 && !/\s/.test(trimmed) && HTTP_URL.test(trimmed)
}

/**
 * Extract pasted files from a ClipboardData object.
 * - Checks both `files` and `items` (some browsers/screenshot tools only populate `items`).
 * - When `text/plain` is ALSO present alongside an image (e.g. copying cells from Excel or
 *   rich HTML), prefer letting the user paste the text instead of hijacking with a screenshot.
 */
export function extractPastedFiles(data: DataTransfer | null | undefined): File[] {
  if (!data) return []
  const files: File[] = Array.from(data.files ?? [])
  if (files.length === 0 && data.items) {
    for (const item of Array.from(data.items)) {
      if (item.kind !== 'file') continue
      const file = item.getAsFile()
      if (file) files.push(file)
    }
  }
  if (files.length === 0) return []
  const plainText = data.getData('text/plain').trim()
  const onlyImages = files.every((file) => file.type.startsWith('image/'))
  if (plainText && onlyImages) return []
  return files
}

export function handleComposerPaste(
  event: { clipboardData: DataTransfer; preventDefault(): void },
  opts: {
    editing: boolean
    textarea: HTMLTextAreaElement | null
    onFiles(files: File[], asFiles: boolean): void
    onWrapLink(url: string): void
  },
): void {
  const files = opts.editing ? [] : extractPastedFiles(event.clipboardData)
  if (files.length > 0) {
    event.preventDefault()
    opts.onFiles(files, false)
    return
  }
  const el = opts.textarea
  const pasted = event.clipboardData.getData('text/plain')
  if (el && el.selectionStart !== el.selectionEnd && isSingleHttpUrl(pasted)) {
    event.preventDefault()
    opts.onWrapLink(pasted.trim())
  }
}
