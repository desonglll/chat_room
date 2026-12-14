/**
 * Direct in-chat jump bus so `ComposerBar`, `PinnedBar`, `InChatSearchBar`, and `MediaViewer`
 * can jump to any message in the currently open `MessageList` while preserving its return-anchor
 * stack and working reliably on repeated clicks of the same message (without URL churn).
 */
type JumpHandler = (messageId: string) => void

const handlers = new Map<string, JumpHandler>()

export function registerChatJumper(chatId: string, handler: JumpHandler): () => void {
  handlers.set(chatId, handler)
  return () => {
    if (handlers.get(chatId) === handler) handlers.delete(chatId)
  }
}

/** Jumps inside an already-open chat; returns false if that chat is not currently mounted. */
export function jumpInChat(chatId: string, messageId: string): boolean {
  if (!chatId || !messageId) return false
  const handler = handlers.get(chatId)
  if (!handler) return false
  handler(messageId)
  return true
}
