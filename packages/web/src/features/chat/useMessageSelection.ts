/** Selection mode of one open chat: the first selected message enters it, none leaves it. Supports Shift+click range selection. */
import { useCallback, useEffect, useRef, useState } from 'react'
import { messageStore, selectTimeline } from '@tg/core'

const EMPTY: ReadonlySet<string> = new Set()

export interface MessageSelection {
  selected: ReadonlySet<string>
  toggle(messageId: string, shiftKey?: boolean): void
  clear(): void
}

export function useMessageSelection(chatId: string): MessageSelection {
  const [selected, setSelected] = useState<ReadonlySet<string>>(EMPTY)
  const anchorRef = useRef<string>('')
  useEffect(() => {
    setSelected(EMPTY)
    anchorRef.current = ''
  }, [chatId])

  const toggle = useCallback(
    (messageId: string, shiftKey = false) => {
      setSelected((current) => {
        const next = new Set(current)
        if (shiftKey && anchorRef.current && anchorRef.current !== messageId) {
          const ids = selectTimeline(chatId)(messageStore.getState()).messages.flatMap((m) =>
            m.type === 'broadcast' && !m.message_id.startsWith('pending:') ? [m.message_id] : [],
          )
          const from = ids.indexOf(anchorRef.current)
          const to = ids.indexOf(messageId)
          if (from >= 0 && to >= 0) {
            const [lo, hi] = from < to ? [from, to] : [to, from]
            for (let i = lo; i <= hi; i += 1) next.add(ids[i]!)
            anchorRef.current = messageId
            return next
          }
        }
        if (!next.delete(messageId)) next.add(messageId)
        anchorRef.current = next.size > 0 ? messageId : ''
        return next
      })
    },
    [chatId],
  )
  const clear = useCallback(() => {
    anchorRef.current = ''
    setSelected(EMPTY)
  }, [])
  return { selected, toggle, clear }
}
