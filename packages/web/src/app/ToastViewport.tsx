import { useStore } from 'zustand/react'
import { toastStore } from './toast'
import '../styles/toast.css'

export function ToastViewport() {
  const items = useStore(toastStore, (state) => state.items)
  return (
    <div className="tg-toast-viewport" aria-live="polite" aria-atomic="true">
      {items.map((item) => (
        <div
          key={item.id}
          className={`tg-toast tg-toast--${item.tone}`}
          role="status"
          onClick={() => toastStore.getState().dismiss(item.id)}
        >
          <span className="tg-toast__text">{item.message}</span>
          {item.action ? (
            <button
              type="button"
              className="tg-toast__action"
              onClick={(event) => {
                event.stopPropagation()
                item.action?.onClick()
                toastStore.getState().dismiss(item.id)
              }}
            >
              {item.action.label}
            </button>
          ) : null}
        </div>
      ))}
    </div>
  )
}
