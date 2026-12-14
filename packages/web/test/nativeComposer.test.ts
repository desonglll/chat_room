import { afterEach, describe, expect, it, mock } from 'bun:test'
import {
  configureNativeComposer,
  normalizeHexColor,
  subscribeNativeComposerEvents,
  supportsNativeComposer,
} from '../src/app/native/nativeComposer'

const g = globalThis as unknown as { window?: Record<string, unknown> }
const origWindow = g.window

describe('nativeComposer bridge', () => {
  afterEach(() => {
    if (origWindow === undefined) delete g.window
    else g.window = origWindow
  })

  it('normalizes 3-digit hex, 6-digit hex, rgb() and invalid inputs', () => {
    expect(normalizeHexColor('#ABC')).toBe('#aabbcc')
    expect(normalizeHexColor('  #3390EC  ')).toBe('#3390ec')
    expect(normalizeHexColor('rgb(24, 24, 24)')).toBe('#181818')
    expect(normalizeHexColor('rgba(51, 144, 236, 0.8)')).toBe('#3390ec')
    expect(normalizeHexColor('transparent')).toBe('')
  })

  it('reports unsupported on plain Web and forwards calls/events when EchoNative is present', async () => {
    g.window = {}
    expect(supportsNativeComposer()).toBe(false)

    const configureComposer = mock(async () => undefined)
    const remove = mock(async () => undefined)
    const listeners = new Map<string, (data: unknown) => void>()
    const addListener = mock(async (event: string, fn: (data: unknown) => void) => {
      listeners.set(event, fn)
      return { remove }
    })

    g.window = {
      Capacitor: {
        isNativePlatform: () => true,
        getPlatform: () => 'ios',
        Plugins: {
          EchoNative: {
            configureComposer,
            addListener,
          },
        },
      },
    }

    expect(supportsNativeComposer()).toBe(true)

    await configureNativeComposer({ visible: true, chatId: 'c1', text: 'hi' })
    expect(configureComposer).toHaveBeenCalledWith({ visible: true, chatId: 'c1', text: 'hi' })

    const onTextChange = mock(() => undefined)
    const onSend = mock(() => undefined)
    const onAction = mock(() => undefined)
    const unsub = subscribeNativeComposerEvents({ onTextChange, onSend, onAction })

    listeners.get('composerTextChange')?.({ text: 'hello', selectionStart: 5, selectionEnd: 5 })
    listeners.get('composerSend')?.({ text: 'hello' })
    listeners.get('composerAction')?.({ action: 'attach' })

    expect(onTextChange).toHaveBeenCalledWith({ text: 'hello', selectionStart: 5, selectionEnd: 5 })
    expect(onSend).toHaveBeenCalledWith({ text: 'hello' })
    expect(onAction).toHaveBeenCalledWith({ action: 'attach' })

    unsub()
    await Promise.resolve()
    expect(remove).toHaveBeenCalledTimes(3)
  })

  it('unsubscribes cleanly when Capacitor native-bridge returns synchronous listener handles', async () => {
    const remove = mock(async () => undefined)
    const addListener = mock(() => ({ remove }))

    g.window = {
      Capacitor: {
        isNativePlatform: () => true,
        getPlatform: () => 'ios',
        Plugins: {
          EchoNative: {
            configureComposer: mock(async () => undefined),
            addListener,
          },
        },
      },
    }

    const unsub = subscribeNativeComposerEvents({
      onTextChange: () => undefined,
      onSend: () => undefined,
      onAction: () => undefined,
      onHeightChange: () => undefined,
    })

    expect(() => unsub()).not.toThrow()
    await Promise.resolve()
    expect(remove).toHaveBeenCalledTimes(4)
  })
})
