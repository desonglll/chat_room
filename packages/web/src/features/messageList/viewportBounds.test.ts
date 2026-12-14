import { describe, expect, test } from 'bun:test'
import type { BroadcastMessage } from '@tg/core'
import { countUnseenIncoming, findFirstUnreadId } from './viewportBounds'

function msg(id: string, sender: string, sec: number, recalled = false): BroadcastMessage {
  return {
    type: 'broadcast',
    message_id: id,
    sender,
    sender_id: sender,
    sender_avatar: '',
    content: id,
    timestamp: new Date(1_700_000_000_000 + sec * 1_000).toISOString(),
    edited_at: null,
    recalled_at: recalled ? new Date().toISOString() : null,
    reply_to: null,
    forwarded_from: null,
    attachment: null,
    favorite_id: null,
    reactions: [],
  }
}

describe('OP-205 viewportBounds', () => {
  test('findFirstUnreadId skips own and recalled messages after read cursor', () => {
    const list = [
      msg('m1', 'bob', 1),
      msg('m2', 'me', 2),
      msg('m3', 'bob', 3, true),
      msg('m4', 'bob', 4),
      msg('m5', 'bob', 5),
    ]
    expect(findFirstUnreadId(list, 'm1', 'me')).toBe('m4')
    expect(findFirstUnreadId(list, 'm5', 'me')).toBe('')
    expect(findFirstUnreadId(list, '', 'me')).toBe('')
  })

  test('countUnseenIncoming falls back to seenTimeMs when seenKey row was deleted', () => {
    const list = [
      msg('m1', 'bob', 10),
      msg('m2', 'bob', 20),
      msg('m4', 'bob', 40),
      msg('m5', 'me', 50),
      msg('m6', 'bob', 60),
    ]
    // m3 (at t=30s) was the seen row and got deleted; only m4 and m6 are strictly newer incoming.
    const seenTimeMs = 1_700_000_000_000 + 30_000
    expect(countUnseenIncoming(list, 'm3', seenTimeMs, 'me')).toBe(2)
    expect(countUnseenIncoming(list, 'm4', seenTimeMs, 'me')).toBe(1)
  })
})
