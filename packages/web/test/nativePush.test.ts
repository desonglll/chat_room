import { afterEach, describe, expect, it, mock } from 'bun:test'
import {
  bindNativePushRouting,
  sendNativeLocalTestNotification,
  showNativeLocalNotification,
} from '../src/app/native/nativePush'

const g = globalThis as unknown as { window?: Record<string, unknown> }
const origWindow = g.window

describe('nativePush & LocalNotifications bridge', () => {
  afterEach(() => {
    if (origWindow === undefined) delete g.window
    else g.window = origWindow
  })

  it('schedules native local notifications with matching channel, thread/group tag, and deep-link extra', async () => {
    const schedule = mock(async () => ({ notifications: [{ id: 1 }] }))
    const checkPermissions = mock(async () => ({ display: 'granted' }))
    g.window = {
      Capacitor: {
        isNativePlatform: () => true,
        getPlatform: () => 'android',
        Plugins: {
          LocalNotifications: { checkPermissions, schedule },
        },
      },
    }

    const ok = await showNativeLocalNotification({
      title: 'Alice',
      body: 'Hello!',
      url: '/chat/room-1?message=m-1',
      tag: 'chat:room-1',
      silent: false,
    })
    expect(ok).toBe(true)
    expect(schedule).toHaveBeenCalledTimes(1)
    const call = (schedule.mock.calls[0] as unknown as [{ notifications: Array<Record<string, unknown>> }])[0]
    const item = call.notifications[0]!
    expect(item.title).toBe('Alice')
    expect(item.body).toBe('Hello!')
    expect(item.channelId).toBe('messages_default')
    expect(item.threadIdentifier).toBe('chat:room-1')
    expect(item.group).toBe('chat:room-1')
    expect(item.smallIcon).toBe('ic_stat_echo')
    expect(item.sound).toBe('default')
    expect(item.extra).toEqual({ url: '/chat/room-1?message=m-1', tag: 'chat:room-1' })

    await showNativeLocalNotification({
      title: 'Muted Chat',
      body: 'Quiet',
      url: '/chat/room-2',
      tag: 'chat:room-2',
      silent: true,
    })
    const silentItem = (schedule.mock.calls[1] as unknown as [{ notifications: Array<Record<string, unknown>> }])[0]
      .notifications[0]!
    expect(silentItem.channelId).toBe('messages_silent')
    expect(silentItem.sound).toBeUndefined()
  })

  it('requests permission when sending a native local test notification', async () => {
    let permission = 'prompt'
    const checkPermissions = mock(async () => ({ display: permission }))
    const requestPermissions = mock(async () => {
      permission = 'granted'
      return { display: 'granted' }
    })
    const schedule = mock(async () => ({ notifications: [{ id: 2 }] }))
    g.window = {
      Capacitor: {
        isNativePlatform: () => true,
        getPlatform: () => 'ios',
        Plugins: {
          LocalNotifications: { checkPermissions, requestPermissions, schedule },
        },
      },
    }

    const ok = await sendNativeLocalTestNotification('Echo Gate', 'Test alert')
    expect(ok).toBe(true)
    expect(requestPermissions).toHaveBeenCalledTimes(1)
    expect(schedule).toHaveBeenCalledTimes(1)
  })

  it('routes both remote push taps and local notification taps to the target chat URL', () => {
    const pushListeners = new Map<string, (data: unknown) => void>()
    const localListeners = new Map<string, (data: unknown) => void>()
    const addEventListener = mock(() => undefined)
    g.window = {
      addEventListener,
      Capacitor: {
        isNativePlatform: () => true,
        getPlatform: () => 'ios',
        Plugins: {
          PushNotifications: {
            addListener: mock(async (ev: string, fn: (data: unknown) => void) => {
              pushListeners.set(ev, fn)
              return { remove: async () => undefined }
            }),
          },
          LocalNotifications: {
            addListener: mock(async (ev: string, fn: (data: unknown) => void) => {
              localListeners.set(ev, fn)
              return { remove: async () => undefined }
            }),
          },
        },
      },
    }

    const navigate = mock(() => undefined)
    const fakeAuthStore = {
      getState: () => ({ session: null }),
      subscribe: () => () => undefined,
    } as never

    bindNativePushRouting(navigate, fakeAuthStore)

    pushListeners.get('pushNotificationActionPerformed')?.({
      notification: { data: { url: '/chat/r1?message=m1' } },
    })
    localListeners.get('localNotificationActionPerformed')?.({
      notification: { extra: { url: '/chat/r2?message=m2' } },
    })

    expect(navigate).toHaveBeenCalledWith('/chat/r1?message=m1')
    expect(navigate).toHaveBeenCalledWith('/chat/r2?message=m2')
  })
})
