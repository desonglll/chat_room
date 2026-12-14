import { afterEach, describe, expect, test } from 'bun:test'
import {
  isCrossOriginApi,
  publicOrigin,
  resolveServerUrl,
  resolveSocketUrl,
  SERVER_ORIGIN_STORAGE_KEY,
  serverOrigin,
  setServerOrigin,
} from './origin'

const origWindow = globalThis.window

function installWindow(origin: string, native = false) {
  const store = new Map<string, string>()
  const parsed = new URL(origin)
  ;(globalThis as unknown as { window: unknown }).window = {
    location: {
      origin: parsed.origin,
      protocol: parsed.protocol,
      host: parsed.host,
    },
    localStorage: {
      getItem: (k: string) => store.get(k) ?? null,
      setItem: (k: string, v: string) => {
        store.set(k, v)
      },
      removeItem: (k: string) => {
        store.delete(k)
      },
    },
    ...(native ? { Capacitor: { isNativePlatform: () => true, getPlatform: () => 'ios' } } : {}),
  }
}

afterEach(() => {
  ;(globalThis as unknown as { window: unknown }).window = origWindow
})

describe('server origin resolution', () => {
  test('same-origin web leaves /api paths relative and uses page origin for sockets', () => {
    installWindow('https://chat.sd-machine.online', false)
    expect(serverOrigin()).toBe('')
    expect(isCrossOriginApi()).toBe(false)
    expect(resolveServerUrl('/api/chats')).toBe('/api/chats')
    expect(resolveSocketUrl('/ws/account')).toBe('wss://chat.sd-machine.online/ws/account')
    expect(publicOrigin()).toBe('https://chat.sd-machine.online')
  })

  test('Capacitor native defaults to production origin and never leaks capacitor:// in share links', () => {
    installWindow('capacitor://localhost', true)
    expect(serverOrigin()).toBe('https://chat.sd-machine.online')
    expect(isCrossOriginApi()).toBe(true)
    expect(resolveServerUrl('/api/attachments/1?key=abc')).toBe(
      'https://chat.sd-machine.online/api/attachments/1?key=abc',
    )
    expect(resolveServerUrl('https://oss.example.com/file.jpg')).toBe('https://oss.example.com/file.jpg')
    expect(resolveSocketUrl('/ws/room-1')).toBe('wss://chat.sd-machine.online/ws/room-1')
    expect(publicOrigin()).toBe('https://chat.sd-machine.online')
  })

  test('runtime override persists and rejects non-http schemes', () => {
    installWindow('capacitor://localhost', true)
    expect(setServerOrigin('https://staging.example.com///')).toBe('https://staging.example.com')
    expect(window.localStorage.getItem(SERVER_ORIGIN_STORAGE_KEY)).toBe('https://staging.example.com')
    expect(resolveServerUrl('/api/users/me')).toBe('https://staging.example.com/api/users/me')
    expect(setServerOrigin('javascript:alert(1)')).toBe('https://chat.sd-machine.online')
  })
})
