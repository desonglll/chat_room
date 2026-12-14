/** Global lightweight toast store for instant action & error feedback. */
import { createStore } from 'zustand/vanilla'

export type ToastTone = 'info' | 'success' | 'error'

export interface ToastAction {
  label: string
  onClick(): void
}

export interface ToastItem {
  id: number
  message: string
  tone: ToastTone
  action?: ToastAction | undefined
}

export interface ToastState {
  items: ToastItem[]
  push(message: string, tone?: ToastTone, durationMs?: number, action?: ToastAction): number
  dismiss(id: number): void
}

let nextId = 1

export const toastStore = createStore<ToastState>()((set) => ({
  items: [],
  push: (message, tone = 'info', durationMs = 2800, action) => {
    const id = nextId++
    set((state) => ({ items: [...state.items.slice(-2), { id, message, tone, action }] }))
    if (durationMs > 0) {
      globalThis.setTimeout(() => {
        set((state) => ({ items: state.items.filter((item) => item.id !== id) }))
      }, durationMs)
    }
    return id
  },
  dismiss: (id) => set((state) => ({ items: state.items.filter((item) => item.id !== id) })),
}))

export function showToast(message: string, tone: ToastTone = 'info', durationMs = 2800, action?: ToastAction): void {
  toastStore.getState().push(message, tone, durationMs, action)
}
