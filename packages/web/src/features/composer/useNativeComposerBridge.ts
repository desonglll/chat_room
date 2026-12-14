/**
 * Connects React's `Composer` state machine to the native iOS (UIKit) & Android (Kotlin)
 * Telegram-parity composer bar when running inside Capacitor.
 *
 * - Yields automatically whenever a full-screen modal (`aria-modal="true"`), MediaViewer,
 *   PendingDialog, or mobile ChatInfo drawer is open so native chrome never floats over dialogs.
 * - Restores immediately when overlays close and cleans up cleanly on unmount.
 * - Implements Telegram's tap-chat-to-dismiss-keyboard gesture cleanly.
 */
import { useEffect, useRef, useState } from 'react'
import type { ComposerBar as ComposerBarState, TextSelection } from '@tg/core'
import { uiStore } from '@tg/core'
import { useStore } from 'zustand/react'
import {
  blurNativeComposer,
  configureNativeComposer,
  focusNativeComposer,
  hideNativeComposer,
  readNativeComposerTheme,
  subscribeNativeComposerEvents,
  supportsNativeComposer,
} from '../../app/native/nativeComposer'
import type { NativeComposerAction } from '../../app/native/types'
import { useComposerBarCopy } from './ComposerBar'
import { mediaViewerStore } from '../mediaViewer/mediaViewerStore'

const OCCLUDING_SELECTOR = '[aria-modal="true"], .tg-mv'

function hasOccludingOverlay(): boolean {
  if (typeof document === 'undefined') return false
  return document.body.querySelector(OCCLUDING_SELECTOR) !== null
}

export interface NativeComposerBridgeOptions {
  hasPendingFiles: boolean
  chatId: string
  text: string
  placeholder: string
  bar: ComposerBarState
  canSend: boolean
  canEdit: boolean
  overLimit: boolean
  charCounter: string
  emojiOpen: boolean
  onTextChange(text: string, selection: TextSelection): void
  onSend(): void
  onToggleEmoji(): void
  onCloseEmoji(): void
  onCancelBar(): void
  onJumpTo(messageId: string): void
}

export interface NativeComposerBridgeState {
  active: boolean
  attachSeq: number
  sendMenuOpen: boolean
  closeSendMenu(): void
}

export function useNativeComposerBridge(options: NativeComposerBridgeOptions): NativeComposerBridgeState {
  const supported = supportsNativeComposer()
  const activePanel = useStore(uiStore, (state) => state.activePanel)
  const mediaViewerOpen = useStore(mediaViewerStore, (state) => state.request !== null)
  const barCopy = useComposerBarCopy(options.chatId, options.bar)
  const [domOccluded, setDomOccluded] = useState(() => (supported ? hasOccludingOverlay() : false))
  const [themeTick, setThemeTick] = useState(0)
  const [attachSeq, setAttachSeq] = useState(0)
  const [sendMenuOpen, setSendMenuOpen] = useState(false)
  const [voiceFallbackOpen, setVoiceFallbackOpen] = useState(false)

  useEffect(() => {
    setSendMenuOpen(false)
    setVoiceFallbackOpen(false)
  }, [options.chatId])

  // On phone/tablet widths, ChatInfo/Settings panels occupy the viewport full-screen.
  const panelOccluded = activePanel !== 'none' && typeof window !== 'undefined' && window.innerWidth < 1024
  const active =
    supported && !voiceFallbackOpen && !options.hasPendingFiles && !mediaViewerOpen && !domOccluded && !panelOccluded

  const callbacksRef = useRef(options)
  callbacksRef.current = options

  // Observe modal / media-viewer overlays so the native composer yields immediately.
  useEffect(() => {
    if (!supported || typeof document === 'undefined') return
    const check = () => setDomOccluded(hasOccludingOverlay())
    check()
    const observer = new MutationObserver(check)
    observer.observe(document.body, {
      childList: true,
      subtree: true,
      attributes: true,
      attributeFilter: ['aria-modal', 'class'],
    })
    return () => observer.disconnect()
  }, [supported])

  // Re-sync native palette whenever Day/Night or accent theme changes.
  useEffect(() => {
    if (!supported || typeof document === 'undefined') return
    const observer = new MutationObserver(() => setThemeTick((tick) => tick + 1))
    observer.observe(document.documentElement, {
      attributes: true,
      attributeFilter: ['data-tg-theme', 'data-tg-accent', 'style'],
    })
    return () => observer.disconnect()
  }, [supported])

  // Subscribe to native composer text/send/action events while mounted in a native chat.
  useEffect(() => {
    if (!supported) return
    let wasKeyboardOpen = false
    return subscribeNativeComposerEvents({
      onTextChange: ({ text, selectionStart, selectionEnd }) => {
        callbacksRef.current.onTextChange(text, { start: selectionStart, end: selectionEnd })
      },
      onSend: () => {
        callbacksRef.current.onSend()
      },
      onAction: ({ action }: { action: NativeComposerAction }) => {
        const cur = callbacksRef.current
        if (action === 'attach') setAttachSeq((seq) => seq + 1)
        else if (action === 'toggleEmoji') {
          if (cur.emojiOpen) {
            cur.onToggleEmoji()
            void focusNativeComposer()
          } else {
            void blurNativeComposer()
            cur.onToggleEmoji()
          }
        } else if (action === 'voice') setVoiceFallbackOpen(true)
        else if (action === 'barCancel') cur.onCancelBar()
        else if (action === 'sendMenu') setSendMenuOpen(true)
        else if (action === 'barTap' && (cur.bar.kind === 'reply' || cur.bar.kind === 'edit')) {
          cur.onJumpTo(cur.bar.messageId)
        }
      },
      onHeightChange: ({ keyboardOpen }) => {
        // When the user taps the native text field to type, dismiss the emoji panel so it
        // never floats awkwardly over the rising keyboard (Telegram iOS/Android behavior).
        if (keyboardOpen && !wasKeyboardOpen && callbacksRef.current.emojiOpen) {
          callbacksRef.current.onCloseEmoji()
        }
        wasKeyboardOpen = keyboardOpen
      },
    })
  }, [supported])

  // Push live state to iOS / Android native composer bar.
  useEffect(() => {
    if (!supported) return
    if (!active) {
      document.documentElement.removeAttribute('data-native-composer')
      void hideNativeComposer()
      return
    }
    document.documentElement.setAttribute('data-native-composer', 'true')
    void configureNativeComposer({
      visible: true,
      chatId: options.chatId,
      text: options.text,
      placeholder: options.placeholder,
      mode: options.bar.kind,
      barTitle: barCopy.title,
      barBody: barCopy.body,
      canSend: options.canSend,
      canEdit: options.canEdit,
      overLimit: options.overLimit,
      charCounter: options.charCounter,
      emojiOpen: options.emojiOpen,
      attachEnabled: options.bar.kind !== 'edit',
      theme: readNativeComposerTheme(),
    })
  }, [
    supported,
    active,
    options.chatId,
    options.text,
    options.placeholder,
    options.bar.kind,
    barCopy.title,
    barCopy.body,
    options.canSend,
    options.canEdit,
    options.overLimit,
    options.charCounter,
    options.emojiOpen,
    themeTick,
  ])

  // Always hide native composer cleanly when Composer unmounts (chat closed, locked, selection mode).
  useEffect(() => {
    if (!supported) return
    return () => {
      document.documentElement.removeAttribute('data-native-composer')
      void hideNativeComposer()
    }
  }, [supported])

  // Telegram UX: tapping the message list while keyboard is open dismisses the keyboard smoothly.
  useEffect(() => {
    if (!active || typeof document === 'undefined') return
    let startX = 0
    let startY = 0
    const onPointerDown = (event: PointerEvent) => {
      startX = event.clientX
      startY = event.clientY
    }
    const onClick = (event: MouseEvent) => {
      if (document.documentElement.getAttribute('data-keyboard-open') !== 'true') return
      if (Math.hypot(event.clientX - startX, event.clientY - startY) > 10) return
      const target = event.target instanceof Element ? event.target : null
      if (!target || !target.closest('.tg-messages')) return
      if (target.closest('button, a, input, textarea, video, audio, [role="button"]')) return
      void blurNativeComposer()
    }
    document.addEventListener('pointerdown', onPointerDown, { passive: true })
    document.addEventListener('click', onClick, { passive: true })
    return () => {
      document.removeEventListener('pointerdown', onPointerDown)
      document.removeEventListener('click', onClick)
    }
  }, [active])

  return {
    active,
    attachSeq,
    sendMenuOpen,
    closeSendMenu: () => setSendMenuOpen(false),
  }
}
