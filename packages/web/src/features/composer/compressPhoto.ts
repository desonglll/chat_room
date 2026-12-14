/**
 * Telegram-style client-side photo compression before upload (active in Photo mode;
 * bypassed completely when "Send as file / 原图" is checked).
 * Turns 4–12 MB phone camera shots and PNG screenshots into crisp ~150–280 KB WebP/JPEG
 * images, slashing OSS storage and egress traffic by 85–95% while speeding up uploads.
 */

const COMPRESSIBLE_MIME = new Set(['image/jpeg', 'image/jpg', 'image/png', 'image/webp'])
export const MAX_PHOTO_EDGE = 1600
export const MIN_COMPRESS_BYTES = 120 * 1024
const WEBP_QUALITY = 0.8
const JPEG_QUALITY = 0.82
const MIN_SAVINGS_RATIO = 0.85

export function shouldCompressPhoto(mimeType: string, sizeBytes: number): boolean {
  if (sizeBytes < MIN_COMPRESS_BYTES) return false
  const normalized = mimeType.split(';')[0]?.trim().toLowerCase() ?? ''
  return COMPRESSIBLE_MIME.has(normalized)
}

export function targetPhotoDimensions(width: number, height: number, maxEdge = MAX_PHOTO_EDGE): [number, number] {
  if (width <= 0 || height <= 0) return [0, 0]
  const longest = Math.max(width, height)
  if (longest <= maxEdge) return [width, height]
  const scale = maxEdge / longest
  return [Math.max(1, Math.round(width * scale)), Math.max(1, Math.round(height * scale))]
}

export function renameWithExtension(name: string, ext: string): string {
  const trimmed = name.trim() || 'photo'
  const dot = trimmed.lastIndexOf('.')
  const stem = dot > 0 ? trimmed.slice(0, dot) : trimmed
  return `${stem}.${ext}`
}

function canvasToBlob(canvas: HTMLCanvasElement, mimeType: string, quality: number): Promise<Blob | null> {
  return new Promise((resolve) => {
    try {
      canvas.toBlob((blob) => resolve(blob), mimeType, quality)
    } catch {
      resolve(null)
    }
  })
}

async function decodeImage(
  file: File,
): Promise<{ source: CanvasImageSource; width: number; height: number; close(): void } | null> {
  if (typeof createImageBitmap === 'function') {
    try {
      const bitmap = await createImageBitmap(file)
      return { source: bitmap, width: bitmap.width, height: bitmap.height, close: () => bitmap.close() }
    } catch {
      // Fall back to HTMLImageElement below (e.g. older WebViews).
    }
  }
  if (typeof Image === 'undefined' || typeof URL === 'undefined') return null
  const url = URL.createObjectURL(file)
  try {
    const img = await new Promise<HTMLImageElement>((resolve, reject) => {
      const el = new Image()
      el.onload = () => resolve(el)
      el.onerror = () => reject(new Error('decode failed'))
      el.src = url
    })
    return {
      source: img,
      width: img.naturalWidth,
      height: img.naturalHeight,
      close: () => URL.revokeObjectURL(url),
    }
  } catch {
    URL.revokeObjectURL(url)
    return null
  }
}

function canvasHasTransparency(ctx: CanvasRenderingContext2D, width: number, height: number): boolean {
  try {
    const data = ctx.getImageData(0, 0, width, height).data
    for (let i = 3; i < data.length; i += 16) {
      if (data[i]! < 255) return true
    }
  } catch {
    return false
  }
  return false
}

export async function compressPhotoForUpload(file: File): Promise<File> {
  if (typeof document === 'undefined' || !shouldCompressPhoto(file.type, file.size)) {
    return file
  }
  const decoded = await decodeImage(file)
  if (!decoded) return file
  try {
    const [w, h] = targetPhotoDimensions(decoded.width, decoded.height)
    if (w <= 0 || h <= 0) return file
    const canvas = document.createElement('canvas')
    canvas.width = w
    canvas.height = h
    const ctx = canvas.getContext('2d')
    if (!ctx) return file
    ctx.drawImage(decoded.source, 0, 0, w, h)

    // Prefer WebP (smaller + preserves alpha); fall back to JPEG for opaque images if WebP unsupported.
    let encoded = await canvasToBlob(canvas, 'image/webp', WEBP_QUALITY)
    let outMime = 'image/webp'
    let outExt = 'webp'
    if (!encoded || encoded.type !== 'image/webp') {
      const hasAlpha = file.type !== 'image/jpeg' && file.type !== 'image/jpg' && canvasHasTransparency(ctx, w, h)
      if (hasAlpha) return file
      encoded = await canvasToBlob(canvas, 'image/jpeg', JPEG_QUALITY)
      outMime = 'image/jpeg'
      outExt = 'jpg'
    }
    if (!encoded || encoded.size >= file.size * MIN_SAVINGS_RATIO) {
      return file
    }
    return new File([encoded], renameWithExtension(file.name, outExt), {
      type: outMime,
      lastModified: file.lastModified,
    })
  } finally {
    decoded.close()
  }
}
