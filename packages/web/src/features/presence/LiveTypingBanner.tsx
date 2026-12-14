import { authStore, presenceStore, selectPresence } from '@tg/core'
import { useStore } from 'zustand/react'
import { TypingIndicator } from './TypingIndicator'
import './livePresence.css'

export function LiveTypingBanner({ chatId }: { chatId: string }) {
  const currentUserId = useStore(authStore, (s) => s.session?.user.id ?? '')
  const typing = useStore(presenceStore, (s) => selectPresence(chatId)(s).typing)
  const visible = typing.filter((item) => item.user_id !== currentUserId)

  if (visible.length === 0) return null

  return (
    <div className="tg-live-typing" role="status" aria-live="polite" aria-label="实时输入预览">
      {visible.map((item) => (
        <div key={item.user_id} className="tg-live-typing__row">
          <span className="tg-live-typing__name">
            <TypingIndicator action={item.action} />
            <span>{item.username || '对方'}</span>
          </span>
          <span className="tg-live-typing__content">
            {item.content ? (
              <>
                {item.content}
                <span className="tg-live-typing__caret" aria-hidden="true" />
              </>
            ) : (
              '正在输入…'
            )}
          </span>
        </div>
      ))}
    </div>
  )
}
