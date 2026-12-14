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
import { browserFetch } from './platform'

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

  test('browserFetch preserves real Response getters in JavaScriptCore/iOS WKWebView while rewriting media URLs', async () => {
    installWindow('capacitor://localhost', true)
    let requestedUrl = ''
    ;(globalThis.window as unknown as { fetch: typeof fetch }).fetch = (async (input: string | URL | Request) => {
      requestedUrl = String(input)
      return new Response(
        JSON.stringify({
          user: { avatar_emoji: '/api/users/u1/avatar?v=1' },
          download_url: '/api/attachments/a1?key=k1',
          external: 'https://cdn.example.com/x.png',
        }),
        { status: 200, headers: { 'content-type': 'application/json' } },
      )
    }) as typeof fetch

    const res = await browserFetch('/api/users/login', { method: 'POST' })
    expect(requestedUrl).toBe('https://chat.sd-machine.online/api/users/login')
    expect(res instanceof Response).toBe(true)
    expect(res.ok).toBe(true)
    expect(res.status).toBe(200)
    expect((await res.clone().text()).length).toBeGreaterThan(0)
    const body = (await res.json()) as {
      user: { avatar_emoji: string }
      download_url: string
      external: string
    }
    expect(body.user.avatar_emoji).toBe('https://chat.sd-machine.online/api/users/u1/avatar?v=1')
    expect(body.download_url).toBe('https://chat.sd-machine.online/api/attachments/a1?key=k1')
    expect(body.external).toBe('https://cdn.example.com/x.png')
  })
})
