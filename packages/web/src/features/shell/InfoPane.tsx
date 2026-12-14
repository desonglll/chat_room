/**
 * The right pane mount. The panel itself is TG-106's `features/chatInfo`; this file keeps
 * the shell's contract (`uiStore.activePanel === 'chatInfo'`) and adds the exit slide:
 * once the store says closed, the panel stays mounted until its exit animation ends.
 * (The exit only plays when the shell renders `<InfoPane />` unconditionally — see the
 * TG-106 integration patch list; with the conditional mount it simply unmounts.)
 */
import { lazy, Suspense, useEffect, useState } from 'react'
import { uiStore } from '@tg/core'
import { useStore } from 'zustand/react'
import { apiClient } from '../../app/client'
import { watchPanelAnchor } from '../chatInfo/panelAnchor'

// TG-806: the panel (with its admin and invite-link screens) is a chunk of its own; it is
// fetched on first open, and the anchor guard above is already armed by then.
const ChatInfoPanel = lazy(() => import('../chatInfo/ChatInfoPanel').then((m) => ({ default: m.ChatInfoPanel })))
const AiAnalystPanel = lazy(() =>
  import('../aiIntelligence/AiAnalystPanel').then((m) => ({ default: m.AiAnalystPanel })),
)

// The message list keeps its anchor across every open/close, whoever triggers it (header
// click, close button, Escape). Module scope: the pin must be taken synchronously inside
// `openPanel`, before this pane even exists. A no-op outside the browser.
watchPanelAnchor(uiStore)

/** Safety net for a missed `animationend` (tab hidden mid-animation). */
const EXIT_FALLBACK_MS = 700

export interface InfoPaneProps {
  onSearchInChat?: ((chatId: string) => void) | undefined
}

export function InfoPane({ onSearchInChat }: InfoPaneProps) {
  const chatId = useStore(uiStore, (state) => state.activeChatId)
  const activePanel = useStore(uiStore, (state) => state.activePanel)
  const open = activePanel === 'chatInfo'
  const aiOpen = activePanel === 'aiAnalyst'
  const closePanel = useStore(uiStore, (state) => state.closePanel)
  const [mounted, setMounted] = useState(open)
  if (open && !mounted) setMounted(true)

  useEffect(() => {
    if (open || !mounted) return
    const timer = setTimeout(() => setMounted(false), EXIT_FALLBACK_MS)
    return () => clearTimeout(timer)
  }, [open, mounted])

  if (!chatId) return null
  if (aiOpen) {
    return (
      <Suspense fallback={null}>
        <AiAnalystPanel chatId={chatId} onClose={closePanel} />
      </Suspense>
    )
  }
  if (!mounted) return null
  return (
    <Suspense fallback={null}>
      <ChatInfoPanel
        chatId={chatId}
        client={apiClient}
        onClose={closePanel}
        onSearchInChat={onSearchInChat}
        closing={!open}
        onExited={() => setMounted(false)}
      />
    </Suspense>
  )
}
