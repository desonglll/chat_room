import { describe, expect, test } from 'bun:test'
import { extractPastedFiles, fallbackFileName, isSingleHttpUrl } from '../composerPaste'

function fakeTransfer(opts: {
  files?: File[]
  items?: Array<{ kind: string; getAsFile(): File | null }>
  text?: string
}) {
  return {
    files: opts.files ?? [],
    items: opts.items ?? [],
    getData: (type: string) => (type === 'text/plain' ? (opts.text ?? '') : ''),
  } as unknown as DataTransfer
}

describe('OP-205 composerPaste helpers', () => {
  test('fallbackFileName infers extension from MIME type', () => {
    expect(fallbackFileName('image/jpeg')).toBe('image.jpg')
    expect(fallbackFileName('image/webp')).toBe('image.webp')
    expect(fallbackFileName('video/mp4')).toBe('video.mp4')
    expect(fallbackFileName('application/pdf')).toBe('file.pdf')
    expect(fallbackFileName('')).toBe('file.bin')
  })

  test('isSingleHttpUrl matches bare http(s) URLs only', () => {
    expect(isSingleHttpUrl('https://chat.sd-machine.online/room')).toBe(true)
    expect(isSingleHttpUrl('  http://example.com  ')).toBe(true)
    expect(isSingleHttpUrl('visit https://example.com now')).toBe(false)
    expect(isSingleHttpUrl('javascript:alert(1)')).toBe(false)
  })

  test('extractPastedFiles prefers plain text when clipboard carries both text and image snapshot', () => {
    const img = new File(['x'], 'snapshot.png', { type: 'image/png' })
    expect(extractPastedFiles(fakeTransfer({ files: [img], text: 'cell1\tcell2' }))).toEqual([])
    expect(extractPastedFiles(fakeTransfer({ files: [img], text: '' }))).toEqual([img])
  })

  test('extractPastedFiles falls back to DataTransfer.items when files is empty', () => {
    const img = new File(['x'], '', { type: 'image/png' })
    const transfer = fakeTransfer({
      files: [],
      items: [{ kind: 'file', getAsFile: () => img }],
    })
    expect(extractPastedFiles(transfer)).toEqual([img])
  })
})
