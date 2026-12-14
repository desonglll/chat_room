/**
 * DOM side-effects for `Composer`:
 * - smooth auto-height preserving scrollTop + re-measuring on container resize (InfoPane toggle);
 * - desktop-only auto-focus on chat switch, reply, edit, or forward (never forces mobile keyboard);
 * - typing-action cancel when tab hides;
 * - chat-level screenshot paste & Escape-to-cancel when focus sits outside the textarea.
 */
import { useEffect, useLayoutEffect, type RefObject } from 'react'
import { isTouchPhoneDevice, extractPastedFiles } from './composerPaste'

export interface ComposerEffectsOptions {
  chatId: string
  text: string
  modeKind: 'none' | 'reply' | 'edit' | 'forward'
  editMessageId: string | undefined
  replyTo: string | null
  textareaRef: RefObject<HTMLTextAreaElement | null>
  onCancel(): boolean
  onCancelTyping(): void
  onFiles(files: File[], asFiles: boolean): void
}

function measureHeight(element: HTMLTextAreaElement) {
  const prevScroll = element.scrollTop
  element.style.height = 'auto'
  element.style.height = `${element.scrollHeight}px`
  element.scrollTop = prevScroll
}

export function useComposerEffects({
  chatId,
  text,
  modeKind,
  editMessageId,
  replyTo,
  textareaRef,
  onCancel,
  onCancelTyping,
  onFiles,
}: ComposerEffectsOptions) {
  // Auto-height on text change + container width change (window resize / InfoPane open-close).
  useLayoutEffect(() => {
    const el = textareaRef.current
    if (el) measureHeight(el)
  }, [text, chatId, textareaRef])

  useEffect(() => {
    const el = textareaRef.current
    if (!el || typeof ResizeObserver === 'undefined') return
    let lastWidth = el.clientWidth
    const observer = new ResizeObserver(() => {
      if (Math.abs(el.clientWidth - lastWidth) < 1) return
      lastWidth = el.clientWidth
      measureHeight(el)
    })
    observer.observe(el)
    return () => observer.disconnect()
  }, [textareaRef])

  // Auto-focus on chat switch (desktop only so mobile soft keyboard never pops unexpectedly).
  useEffect(() => {
    if (isTouchPhoneDevice()) return
    const el = textareaRef.current
    if (!el) return
    const active = document.activeElement
    if (active && active !== document.body && active.closest('input, textarea, [role="dialog"]')) return
    el.focus({ preventScroll: true })
  }, [chatId, textareaRef])

  // Entering edit mode focuses the input with caret at the end.
  useLayoutEffect(() => {
    const el = textareaRef.current
    if (!editMessageId || !el) return
    el.focus()
    el.setSelectionRange(el.value.length, el.value.length)
  }, [editMessageId, textareaRef])

  // Entering forward or reply mode focuses input on desktop.
  useEffect(() => {
    if (modeKind !== 'forward' && !replyTo) return
    if (isTouchPhoneDevice()) return
    textareaRef.current?.focus({ preventScroll: true })
  }, [modeKind, replyTo, textareaRef])

  // Stop typing indicator when the browser tab becomes hidden.
  useEffect(() => {
    const onVis = () => {
      if (document.visibilityState === 'hidden') onCancelTyping()
    }
    document.addEventListener('visibilitychange', onVis)
    return () => document.removeEventListener('visibilitychange', onVis)
  }, [onCancelTyping])

  // Allow pasting screenshots anywhere in the chat pane (outside editable inputs) and Escape to cancel bar.
  useEffect(() => {
    const onWindowPaste = (event: ClipboardEvent) => {
      if (modeKind === 'edit') return
      const target = event.target
      if (
        target instanceof HTMLElement &&
        target.closest('input, textarea, [contenteditable="true"], [role="dialog"]')
      ) {
        return
      }
      const files = extractPastedFiles(event.clipboardData)
      if (files.length === 0) return
      event.preventDefault()
      onFiles(files, false)
    }
    const onWindowKey = (event: KeyboardEvent) => {
      if (event.key !== 'Escape' || event.defaultPrevented || modeKind === 'none') return
      const target = event.target
      if (target instanceof HTMLElement && target.closest('[role="dialog"], [role="menu"]')) return
      if (onCancel()) event.preventDefault()
    }
    window.addEventListener('paste', onWindowPaste)
    document.addEventListener('keydown', onWindowKey)
    return () => {
      window.removeEventListener('paste', onWindowPaste)
      document.removeEventListener('keydown', onWindowKey)
    }
  }, [modeKind, onCancel, onFiles])
}
