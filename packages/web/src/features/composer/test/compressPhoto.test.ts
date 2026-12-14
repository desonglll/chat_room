import { describe, expect, it } from 'bun:test'
import {
  MAX_PHOTO_EDGE,
  MIN_COMPRESS_BYTES,
  renameWithExtension,
  shouldCompressPhoto,
  targetPhotoDimensions,
} from '../compressPhoto'

describe('client-side photo compression helpers', () => {
  it('selects only static raster photos above the size threshold', () => {
    expect(shouldCompressPhoto('image/jpeg', MIN_COMPRESS_BYTES)).toBe(true)
    expect(shouldCompressPhoto('image/png', 2 * 1024 * 1024)).toBe(true)
    expect(shouldCompressPhoto('image/webp', 500 * 1024)).toBe(true)
    expect(shouldCompressPhoto('image/jpeg', MIN_COMPRESS_BYTES - 1)).toBe(false)
    expect(shouldCompressPhoto('image/gif', 4 * 1024 * 1024)).toBe(false)
    expect(shouldCompressPhoto('image/svg+xml', 500 * 1024)).toBe(false)
    expect(shouldCompressPhoto('application/vnd.android.package-archive', 5 * 1024 * 1024)).toBe(false)
  })

  it('scales down large photos preserving aspect ratio without upscaling small ones', () => {
    expect(targetPhotoDimensions(4032, 3024)).toEqual([MAX_PHOTO_EDGE, 1200])
    expect(targetPhotoDimensions(3024, 4032)).toEqual([1200, MAX_PHOTO_EDGE])
    expect(targetPhotoDimensions(800, 600)).toEqual([800, 600])
  })

  it('replaces filename extensions cleanly', () => {
    expect(renameWithExtension('IMG_1234.PNG', 'webp')).toBe('IMG_1234.webp')
    expect(renameWithExtension('photo', 'jpg')).toBe('photo.jpg')
  })
})
