import { useStore } from 'zustand/react'
import { toastStore } from './toast'
import '../styles/toast.css'

export function ToastViewport() {
  const items = useStore(toastStore, (state) => state.items)
  if (items.length === 0) return null
  return (
    <div className="tg-toast-viewport" aria-live="polite" aria-atomic="true">
      {items.map((item) => (
        <button
          key={item.id}
          type="button"
          className={`tg-toast tg-toast--${item.tone}`}
          onClick={() => toastStore.getState().dismiss(item.id)}
        >
          {item.message}
        </button>
      ))}
    </div>
  )
}
