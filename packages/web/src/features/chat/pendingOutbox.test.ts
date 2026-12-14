import { describe, expect, test } from 'bun:test'
import type { CoreClock } from '@tg/core'
import { createPendingOutbox } from './pendingOutbox'

function fakeClock() {
  let now = 0
  let nextId = 1
  const timers = new Map<number, { at: number; fn: () => void }>()
  const clock: CoreClock = {
    now: () => now,
    setTimeout(fn, ms) {
      const id = nextId++
      timers.set(id, { at: now + ms, fn })
      return id
    },
    clearTimeout(id) {
      timers.delete(id as number)
    },
  }
  const advance = (ms: number) => {
    now += ms
    for (const [id, entry] of [...timers]) {
      if (entry.at <= now) {
        timers.delete(id)
        entry.fn()
      }
    }
  }
  return { clock, advance }
}

describe('OP-205 pendingOutbox', () => {
  test('marks unacknowledged sends failed after 15s timeout and allows retry/discard', () => {
    const { clock, advance } = fakeClock()
    const failed: string[] = []
    const outbox = createPendingOutbox(clock, (id) => failed.push(id))
    const frame = { type: 'message' as const, content: 'hello', client_message_id: 'c1' }

    outbox.track('c1', frame, true)
    advance(14_999)
    expect(failed).toEqual([])
    advance(1)
    expect(failed).toEqual(['c1'])

    expect(outbox.takeForRetry('c1')).toEqual(frame)
    outbox.track('c1', frame, true)
    outbox.acknowledge('c1')
    advance(20_000)
    expect(failed).toEqual(['c1'])
  })

  test('failInFlight fails active sends immediately on disconnect', () => {
    const { clock } = fakeClock()
    const failed: string[] = []
    const outbox = createPendingOutbox(clock, (id) => failed.push(id))
    outbox.track('c2', { type: 'message', content: 'hi', client_message_id: 'c2' }, true)
    outbox.failInFlight()
    expect(failed).toEqual(['c2'])
    outbox.discard('c2')
    expect(outbox.takeForRetry('c2')).toBeNull()
  })
})
