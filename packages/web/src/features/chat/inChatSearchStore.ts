import { createStore } from 'zustand/vanilla'
import { registerSignOutCleanup } from '../../app/session'

export interface InChatSearchState {
  openChatId: string | null
  query: string
  open(chatId: string): void
  setQuery(query: string): void
  close(): void
}

export const inChatSearchStore = createStore<InChatSearchState>()((set) => ({
  openChatId: null,
  query: '',
  open: (chatId) => set((state) => ({ openChatId: chatId, query: state.openChatId === chatId ? state.query : '' })),
  setQuery: (query) => set({ query }),
  close: () => set({ openChatId: null, query: '' }),
}))

registerSignOutCleanup(() => inChatSearchStore.setState({ openChatId: null, query: '' }))
