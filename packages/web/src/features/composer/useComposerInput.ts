/**
 * Everything the textarea itself does: caret/selection tracking, text splicing with
 * caret restore, @mention state, and the keydown router (mention navigation → format
 * shortcuts → quick calculator → Escape → ↑ edits last → Enter sends). Pure decisions
 * come from `@tg/core` (`findMentionQuery`, `formatShortcut`, `applyFormat`,
 * `shouldCalculateExpression`); this hook only wires them to DOM events.
 */
import { replyStep } from '../shortcuts/keymap'
import { useEffect, useLayoutEffect, useMemo, useRef, useState, type KeyboardEvent, type RefObject } from 'react'
import type { ChatMember, FormatKind, SendShortcut, TextSelection } from '@tg/core'
import {
  applyFormat,
  applyMention,
  evaluateArithmeticExpression,
  findMentionQuery,
  formatShortcut,
  matchMentionCandidates,
  shouldCalculateExpression,
} from '@tg/core'
import type { ComposerController } from './composerController'
import type { PickedCustomEmoji } from '../customEmoji/CustomEmojiGrid'
import { isTouchPhoneDevice } from './composerPaste'

/** Safari fires `compositionend` right before the confirming `keydown(Enter)`. */
const SAFARI_IME_GRACE_MS = 80

export interface ComposerInputOptions {
  chatId?: string
  text: string
  isEditing?: boolean
  controller: ComposerController
  members: readonly ChatMember[]
  currentUserId: string
  sendShortcut: SendShortcut
  onSubmit(): void
  /** ↑ in an empty input: Telegram edits your last message. */
  onEditLast(): boolean
  /** TG-606: Ctrl/⌘+↑/↓ — reply to an older (−1) or newer (+1) message; false = not handled. */
  onReplyStep?(step: -1 | 1): boolean
  /** Triggered when Cmd/Ctrl+K is pressed while text is selected (opens link input). */
  onOpenLinkEditor?(): void
  /** Called when emoji/mention/format updates text programmatically without a DOM textarea. */
  onProgrammaticTextChange?(text: string, selection: TextSelection): void
}

export interface ComposerInputHandle {
  textareaRef: RefObject<HTMLTextAreaElement | null>
  selection: TextSelection
  mentionCandidates: readonly ChatMember[]
  mentionIndex: number
  setMentionIndex(index: number): void
  pickMention(member: ChatMember): void
  format(kind: FormatKind, url?: string): void
  insert(value: string): void
  /** TG-1206: a custom emoji from the panel — fallback text plus its entity in the draft. */
  insertCustom(emoji: PickedCustomEmoji): void
  calcError: string
  syncSelection(): void
  syncExternalSelection(next: TextSelection): void
  clearSelection(): void
  onCompositionStart(): void
  onCompositionEnd(): void
  onKeyDown(event: KeyboardEvent<HTMLTextAreaElement>): void
  onChange(text: string): void
}

export function useComposerInput(options: ComposerInputOptions): ComposerInputHandle {
  const { chatId = '', text, controller } = options
  const textareaRef = useRef<HTMLTextAreaElement | null>(null)
  const pendingCaret = useRef<TextSelection | null>(null)
  const pendingFocus = useRef(true)
  const composingRef = useRef(false)
  const compositionEndedAt = useRef(0)
  const [selection, setSelection] = useState<TextSelection>({ start: text.length, end: text.length })
  const [mentionIndex, setMentionIndex] = useState(0)
  const [dismissedMentionAt, setDismissedMentionAt] = useState(-1)
  const [calcError, setCalcError] = useState('')

  // Reset ephemeral selection/popup state on chat switch so nothing leaks across chats.
  useEffect(() => {
    pendingCaret.current = null
    composingRef.current = false
    setSelection({ start: 0, end: 0 })
    setMentionIndex(0)
    setDismissedMentionAt(-1)
    setCalcError('')
  }, [chatId])

  const mention = selection.start === selection.end ? findMentionQuery(text, selection.end) : null
  const mentionCandidates = useMemo(
    () =>
      mention && mention.start !== dismissedMentionAt
        ? matchMentionCandidates(options.members, mention.query, { excludeUserId: options.currentUserId })
        : [],
    [mention?.start, mention?.query, dismissedMentionAt, options.members, options.currentUserId],
  )
  const activeMention = Math.min(mentionIndex, Math.max(0, mentionCandidates.length - 1))

  // Restore the caret after a programmatic edit once React has written the new value.
  useLayoutEffect(() => {
    const target = pendingCaret.current
    if (!target) return
    pendingCaret.current = null
    const element = textareaRef.current
    if (element) {
      if (pendingFocus.current) element.focus()
      element.setSelectionRange(target.start, target.end)
    } else {
      options.onProgrammaticTextChange?.(text, target)
    }
    pendingFocus.current = true
    setSelection(target)
  }, [text])

  function replace(next: string, caret: TextSelection, focusInput = true) {
    if (next === text) {
      const element = textareaRef.current
      if (element) {
        if (focusInput) element.focus()
        element.setSelectionRange(caret.start, caret.end)
      }
      setSelection(caret)
      return
    }
    pendingFocus.current = focusInput
    pendingCaret.current = caret
    setCalcError('')
    controller.input(next)
  }

  function syncSelection() {
    const element = textareaRef.current
    if (!element) return
    const next = { start: element.selectionStart, end: element.selectionEnd }
    setSelection((current) => (current.start === next.start && current.end === next.end ? current : next))
  }

  function syncExternalSelection(next: TextSelection) {
    setSelection((current) => (current.start === next.start && current.end === next.end ? current : next))
  }

  function clearSelection() {
    setSelection((current) => (current.start === current.end ? current : { start: current.end, end: current.end }))
  }

  function currentSelection(): TextSelection {
    const element = textareaRef.current
    return element ? { start: element.selectionStart, end: element.selectionEnd } : selection
  }

  function pickMention(member: ChatMember) {
    if (!mention) return
    const result = applyMention(text, mention, member.username)
    setMentionIndex(0)
    replace(result.text, { start: result.caret, end: result.caret })
  }

  function format(kind: FormatKind, url?: string) {
    const result = applyFormat(text, currentSelection(), kind, url)
    replace(result.text, result.selection)
  }

  function insert(value: string) {
    const { start, end } = currentSelection()
    const caret = start + value.length
    // Avoid force-popping the mobile soft keyboard when tapping an emoji from the panel.
    replace(text.slice(0, start) + value + text.slice(end), { start: caret, end: caret }, !isTouchPhoneDevice())
  }

  function insertCustom(emoji: PickedCustomEmoji) {
    const result = controller.insertCustomEmoji(currentSelection(), emoji)
    if (!result) {
      insert(emoji.emoji)
      return
    }
    pendingFocus.current = !isTouchPhoneDevice()
    pendingCaret.current = { start: result.caret, end: result.caret }
    setCalcError('')
  }

  function handleMentionKeys(event: KeyboardEvent<HTMLTextAreaElement>): boolean {
    if (mentionCandidates.length === 0 || !mention) return false
    if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
      const step = event.key === 'ArrowDown' ? 1 : -1
      setMentionIndex((activeMention + step + mentionCandidates.length) % mentionCandidates.length)
      return true
    }
    if ((event.key === 'Enter' && !event.shiftKey) || event.key === 'Tab') {
      pickMention(mentionCandidates[activeMention]!)
      return true
    }
    if (event.key === 'Escape') {
      setDismissedMentionAt(mention.start)
      return true
    }
    return false
  }

  function onKeyDown(event: KeyboardEvent<HTMLTextAreaElement>) {
    const native = event.nativeEvent
    const recentlyComposed = performance.now() - compositionEndedAt.current < SAFARI_IME_GRACE_MS
    const composing =
      composingRef.current ||
      native.isComposing ||
      native.keyCode === 229 ||
      (event.key === 'Enter' && recentlyComposed)
    if (composing) return
    if (handleMentionKeys(event)) {
      event.preventDefault()
      return
    }
    const formatKind = formatShortcut(event)
    if (formatKind) {
      event.preventDefault()
      if (formatKind === 'link') {
        const sel = currentSelection()
        if (sel.start !== sel.end && options.onOpenLinkEditor) options.onOpenLinkEditor()
        else format('link', '')
      } else {
        format(formatKind)
      }
      return
    }
    const calculatorKey = {
      key: event.key,
      altKey: event.altKey,
      shiftKey: event.shiftKey,
      metaKey: event.metaKey,
      ctrlKey: event.ctrlKey,
      isComposing: native.isComposing,
      keyCode: native.keyCode,
    }
    if (shouldCalculateExpression(calculatorKey, composing)) {
      event.preventDefault()
      const result = evaluateArithmeticExpression(text)
      if (result.ok) replace(result.value, { start: result.value.length, end: result.value.length })
      else setCalcError(result.error)
      return
    }
    if (event.key === 'Escape') {
      if (controller.cancel()) event.preventDefault()
      return
    }
    const step = replyStep({ ...calculatorKey, editable: true })
    if (step !== null) {
      if (options.onReplyStep?.(step)) event.preventDefault()
      return
    }
    if (
      event.key === 'ArrowUp' &&
      text === '' &&
      !options.isEditing &&
      !event.shiftKey &&
      !event.altKey &&
      !event.ctrlKey &&
      !event.metaKey
    ) {
      if (options.onEditLast()) event.preventDefault()
      return
    }
    if (event.key !== 'Enter' || event.altKey) return
    const hasMod = event.ctrlKey || event.metaKey
    if (hasMod) {
      if (!event.shiftKey) {
        event.preventDefault()
        options.onSubmit()
      }
      return
    }
    if (isTouchPhoneDevice()) return
    // In `shift-enter` (Ctrl/⌘+Enter) mode, plain Enter and Shift+Enter both insert newlines.
    if (options.sendShortcut === 'enter' && !event.shiftKey) {
      event.preventDefault()
      options.onSubmit()
    }
  }

  return {
    textareaRef,
    selection,
    mentionCandidates,
    mentionIndex: activeMention,
    setMentionIndex,
    pickMention,
    format,
    insert,
    insertCustom,
    calcError,
    syncSelection,
    syncExternalSelection,
    clearSelection,
    onCompositionStart() {
      composingRef.current = true
    },
    onCompositionEnd() {
      composingRef.current = false
      compositionEndedAt.current = performance.now()
    },
    onKeyDown,
    onChange(next) {
      setCalcError('')
      setDismissedMentionAt(-1)
      setMentionIndex(0)
      controller.input(next)
    },
  }
}
