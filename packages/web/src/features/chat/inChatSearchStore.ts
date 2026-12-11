import { createStore } from 'zustand/vanilla'
import { registerSignOutCleanup } from '../../app/session'

export interface InChatSearchState {
  openChatId: string | null
  open(chatId: string): void
  close(): void
}

export const inChatSearchStore = createStore<InChatSearchState>()((set) => ({
  openChatId: null,
  open: (chatId) => set({ openChatId: chatId }),
  close: () => set({ openChatId: null }),
}))

registerSignOutCleanup(() => inChatSearchStore.setState({ openChatId: null }))
