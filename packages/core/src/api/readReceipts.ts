/** Per-message read/unread member breakdown (`GET /api/chats/:id/messages/:messageId/reads`). */
import type { MessageReadDetails } from '../types'
import type { ApiClient } from './http'

export function getMessageReadReceipts(
  client: ApiClient,
  chatId: string,
  messageId: string,
  token: string,
): Promise<MessageReadDetails> {
  return client.json<MessageReadDetails>(
    'GET',
    `/api/chats/${encodeURIComponent(chatId)}/messages/${encodeURIComponent(messageId)}/reads`,
    { token },
  )
}
