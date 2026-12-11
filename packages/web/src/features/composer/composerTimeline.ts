import { messageStore } from '@tg/core'

/** TG-606: messages a keyboard reply can target, oldest first. */
export function replyableIds(chatId: string): string[] {
  return (messageStore.getState().timelines[chatId]?.messages ?? []).flatMap((message) =>
    message.type === 'broadcast' && !message.recalled_at && !message.message_id.startsWith('pending:')
      ? [message.message_id]
      : [],
  )
}

export function lastOwnMessageId(chatId: string, userId: string): string | null {
  const list = messageStore.getState().timelines[chatId]?.messages ?? []
  for (let i = list.length - 1; i >= 0; i -= 1) {
    const m = list[i]!
    if (
      m.type === 'broadcast' &&
      m.sender_id === userId &&
      !m.recalled_at &&
      !m.poll &&
      !m.message_id.startsWith('pending:') &&
      m.content
    ) {
      return m.message_id
    }
  }
  return null
}
