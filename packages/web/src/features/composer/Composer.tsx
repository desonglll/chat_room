/**
 * TG-104/OP-205 — Telegram-parity composer: emoji, auto-growing textarea (reply/edit/forward
 * bar, @mention list, format toolbar, link preview), attach menu, and send ↔ voice button.
 */
import { lazy, Suspense, useCallback, useEffect, useId, useMemo, useRef, useState, type ClipboardEvent } from 'react'
import type { ChatMember, Sticker } from '@tg/core'
import {
  activeComposerBar,
  composerStore,
  evaluateArithmeticExpression,
  joinClauses,
  labelled,
  settingsStore,
} from '@tg/core'
import { IconButton } from '@tg/ui'
import { useStore } from 'zustand/react'
import { showToast } from '../../app/toast'
import { jumpInChat } from '../chat/chatJumpBus'
import { MAX_MESSAGE_CHARS } from '../chat/chatSessionTypes'
import { AttachMenu } from './AttachMenu'
import { nextReplyTarget } from '../shortcuts/keymap'
import { ComposerBar } from './ComposerBar'
import { ComposerRightSlot } from './ComposerRightSlot'
import type { ComposerSessionApi } from './composerController'
import { extractPastedFiles, isSingleHttpUrl, isTouchPhoneDevice } from './composerPaste'
import { DropZone } from './DropZone'
const ComposerLinkPreview = lazy(() =>
  import('../linkPreview/ComposerLinkPreview').then((m) => ({ default: m.ComposerLinkPreview })),
)
const FormatToolbar = lazy(() => import('./FormatToolbar').then((m) => ({ default: m.FormatToolbar })))
const StickerSuggestions = lazy(() =>
  import('../sticker/suggest/StickerSuggestions').then((m) => ({ default: m.StickerSuggestions })),
)
import { SmileGlyph } from './icons'
import { MentionPopup, mentionOptionId } from './MentionPopup'

const ScheduledEntry = lazy(() => import('./ScheduledEntry').then((m) => ({ default: m.ScheduledEntry })))
const PendingDialog = lazy(() => import('./PendingDialog').then((m) => ({ default: m.PendingDialog })))
import { useComposerController } from './useComposerController'
import { useComposerEffects } from './useComposerEffects'
import { useComposerInput } from './useComposerInput'
import { usePendingBatch } from './usePendingBatch'
import { stickerLibrary } from '../sticker/stickerLibrary'
import { t } from '../../i18n/index'
import { useForwardNotice } from './forwardNotice'
import { lastOwnMessageId, replyableIds } from './composerTimeline'

export interface ComposerProps {
  chatId: string
  currentUserId: string
  /** The chat's members, for @mention autocomplete. */
  members: readonly ChatMember[]
  session: ComposerSessionApi
  /** False while the chat socket is not online or slow-mode cooldown is active. */
  canSend?: boolean
  /** Editing an existing message stays enabled during slow mode while the socket is sendable. */
  canEdit?: boolean
}

/** A draft that is only arithmetic gets a «= 42 · Alt+Enter» hint (quick calculator). */
const ARITHMETIC = /^[\d\s.+\-*/×÷()（）]*\d[\d\s.+\-*/×÷()（）]*[+\-*/×÷][\d\s.+\-*/×÷()（）]*\d[\s)）]*$/
const COUNTER_THRESHOLD = MAX_MESSAGE_CHARS - 496

export function Composer({ chatId, currentUserId, members, session, canSend = true, canEdit }: ComposerProps) {
  const { sendMessage, setDraftText, sendFrame } = session
  const stableSession = useMemo(
    () => ({ sendMessage, setDraftText, sendFrame }),
    [sendMessage, setDraftText, sendFrame],
  )
  const controller = useComposerController(chatId, stableSession)
  const forwardNotice = useForwardNotice(chatId)
  const draftText = useStore(composerStore, (state) => state.drafts[chatId]?.text ?? '')
  const replyTo = useStore(composerStore, (state) => state.drafts[chatId]?.replyToMessageId ?? null)
  const edit = useStore(composerStore, (state) => state.editing[chatId] ?? null)
  const forward = useStore(composerStore, (state) => state.forwarding[chatId] ?? null)
  const sendShortcut = useStore(settingsStore, (state) => state.sendShortcut)
  const bar = activeComposerBar({ replyToMessageId: replyTo, edit, forward })
  const text = edit ? edit.text : draftText
  const effectiveCanSubmit = bar.kind === 'edit' ? (canEdit ?? canSend) : canSend

  const rootRef = useRef<HTMLElement>(null)
  const emojiRef = useRef<HTMLButtonElement>(null)
  const [emojiOpen, setEmojiOpen] = useState(false)
  const [linkSeq, setLinkSeq] = useState(0)
  const mentionListId = useId()
  const pending = usePendingBatch(chatId, controller, replyTo)

  // Reset open emoji panel on chat switch.
  useEffect(() => {
    setEmojiOpen(false)
    setLinkSeq(0)
  }, [chatId])

  const submit = () => {
    if (!effectiveCanSubmit) return
    const outcome = controller.submit()
    if (outcome === 'too_long') showToast(t('w.ux.tooLong', MAX_MESSAGE_CHARS), 'error')
    else if (outcome === 'offline') showToast(t('w.ux.sendFailedToast'), 'error')
  }

  const input = useComposerInput({
    chatId,
    text,
    isEditing: bar.kind === 'edit',
    controller,
    members,
    currentUserId,
    sendShortcut,
    onSubmit: submit,
    onOpenLinkEditor: () => setLinkSeq((seq) => seq + 1),
    onEditLast: () => {
      const id = lastOwnMessageId(chatId, currentUserId)
      return id ? controller.edit(id) : false
    },
    onReplyStep: (step) => {
      const current = composerStore.getState().drafts[chatId]?.replyToMessageId ?? null
      const next = nextReplyTarget(replyableIds(chatId), current, step)
      if (next) controller.reply(next)
      else if (current) controller.cancel()
      return next !== null || current !== null
    },
  })

  // A reply target set from outside (a message's «回复» menu writes the store directly)
  // still has to reach the cloud draft, so every change is pushed through the session.
  const syncedReply = useRef({ chatId, replyTo })
  useEffect(() => {
    const previous = syncedReply.current
    syncedReply.current = { chatId, replyTo }
    // A chat switch is not a reply change: the new chat's value came from its own draft.
    if (previous.chatId !== chatId || previous.replyTo === replyTo) return
    setDraftText(composerStore.getState().drafts[chatId]?.text ?? '')
  }, [chatId, replyTo, setDraftText])

  const addFiles = useCallback(
    (files: File[], asFiles: boolean) => {
      if (bar.kind === 'edit') return
      const startingFresh = pending.batch.items.length === 0
      if (asFiles && startingFresh) pending.setSendAsFiles(true)
      const currentDraft = startingFresh ? (composerStore.getState().drafts[chatId]?.text ?? '') : ''
      pending.add(files, currentDraft)
      if (startingFresh && currentDraft) controller.input('')
    },
    [bar.kind, chatId, controller, pending],
  )

  const cancelTyping = useCallback(() => {
    controller.uploadFinished()
  }, [controller])

  useComposerEffects({
    chatId,
    text,
    modeKind: bar.kind,
    editMessageId: edit?.messageId,
    replyTo,
    textareaRef: input.textareaRef,
    onCancel: () => controller.cancel(),
    onCancelTyping: cancelTyping,
    onFiles: addFiles,
  })

  const onPaste = (event: ClipboardEvent<HTMLTextAreaElement>) => {
    const files = bar.kind === 'edit' ? [] : extractPastedFiles(event.clipboardData)
    if (files.length > 0) {
      event.preventDefault()
      addFiles(files, false)
      return
    }
    // Telegram shortcut: pasting a URL over selected text turns it into a markdown link.
    const el = input.textareaRef.current
    const pasted = event.clipboardData.getData('text/plain')
    if (el && el.selectionStart !== el.selectionEnd && isSingleHttpUrl(pasted)) {
      event.preventDefault()
      input.format('link', pasted.trim())
    }
  }

  // TG-303: a sticker goes out over HTTP (not the socket) and consumes the reply bar.
  const sendSticker = (sticker: Sticker) => {
    if (!canSend) return
    void stickerLibrary().send({ chatId, sticker, replyTo })
    controller.consumeReply()
  }

  const charCount = [...text].length
  const overLimit = charCount > MAX_MESSAGE_CHARS
  const showCounter = charCount >= COUNTER_THRESHOLD
  const hasPayload = text.trim() !== '' || bar.kind === 'forward'
  const showSend = hasPayload || bar.kind === 'edit'
  const calc = !edit && ARITHMETIC.test(text) ? evaluateArithmeticExpression(text) : null
  const selecting = input.selection.start !== input.selection.end
  const mentionOpen = input.mentionCandidates.length > 0
  const enterKeyHint = isTouchPhoneDevice() || sendShortcut === 'shift-enter' ? 'enter' : 'send'

  return (
    <footer className="tg-compose" ref={rootRef} data-mode={bar.kind}>
      <div className="tg-compose__field">
        <ComposerBar
          chatId={chatId}
          bar={bar}
          onCancel={() => controller.cancel()}
          onJumpTo={(messageId) => void jumpInChat(chatId, messageId)}
        />
        {/* TG-408: the draft's link card, dismissible. */}
        {bar.kind !== 'edit' && /https?:\/\//i.test(text) ? (
          <Suspense fallback={null}>
            <ComposerLinkPreview chatId={chatId} text={text} />
          </Suspense>
        ) : null}
        {mentionOpen ? (
          <MentionPopup
            id={mentionListId}
            candidates={input.mentionCandidates}
            activeIndex={input.mentionIndex}
            onPick={input.pickMention}
            onHover={input.setMentionIndex}
          />
        ) : null}
        {selecting && !mentionOpen ? (
          <Suspense fallback={null}>
            <FormatToolbar
              onFormat={input.format}
              linkTriggerSeq={linkSeq}
              onReturnFocus={() => input.textareaRef.current?.focus()}
            />
          </Suspense>
        ) : null}
        {edit || mentionOpen || text.trim() === '' ? null : (
          <Suspense fallback={null}>
            <StickerSuggestions
              draft={text}
              disabled={!canSend}
              onPick={(sticker) => {
                sendSticker(sticker)
                controller.input('')
              }}
            />
          </Suspense>
        )}
        <div className="tg-compose__row">
          <IconButton
            ref={emojiRef}
            label={t('w.composer.fecd66')}
            className="tg-compose__tool"
            aria-expanded={emojiOpen}
            onClick={() => setEmojiOpen((open) => !open)}
          >
            <SmileGlyph />
          </IconButton>
          <textarea
            ref={input.textareaRef}
            className="tg-compose__input"
            value={text}
            rows={1}
            enterKeyHint={enterKeyHint}
            placeholder={edit ? t('w.composer.4c92ed') : t('w.composer.ae4564')}
            aria-label={t('w.composer.acbc5a')}
            role={mentionOpen ? 'combobox' : undefined}
            aria-expanded={mentionOpen ? true : undefined}
            aria-controls={mentionOpen ? mentionListId : undefined}
            aria-activedescendant={mentionOpen ? mentionOptionId(mentionListId, input.mentionIndex) : undefined}
            onChange={(event) => {
              input.onChange(event.target.value)
              input.syncSelection()
            }}
            onCompositionStart={input.onCompositionStart}
            onCompositionEnd={input.onCompositionEnd}
            onSelect={input.syncSelection}
            onBlur={(event) => {
              cancelTyping()
              const next = event.relatedTarget
              if (!(next instanceof HTMLElement && next.closest('.tg-compose__format'))) {
                input.clearSelection()
              }
            }}
            onKeyDown={input.onKeyDown}
            onPaste={onPaste}
          />
          {showCounter ? (
            <span className="tg-compose__counter" data-over={overLimit || undefined} aria-live="polite">
              {overLimit
                ? t('w.ux.charsOver', charCount - MAX_MESSAGE_CHARS)
                : t('w.ux.charsLeft', MAX_MESSAGE_CHARS - charCount)}
            </span>
          ) : null}
          {calc?.ok ? (
            <span className="tg-compose__calc" aria-live="polite">
              = {calc.value}
              <kbd>Alt+Enter</kbd>
            </span>
          ) : null}
          <Suspense fallback={null}>
            <ScheduledEntry chatId={chatId} />
          </Suspense>
          {bar.kind !== 'edit' ? <AttachMenu chatId={chatId} onFiles={addFiles} /> : null}
        </div>
        {forwardNotice ? (
          <p className="tg-compose__notice" role="alert">
            {forwardNotice}
          </p>
        ) : null}
        {input.calcError ? (
          <p className="tg-compose__notice" role="alert">
            {input.calcError}
          </p>
        ) : null}
        {pending.rejected.length > 0 && pending.batch.items.length === 0 ? (
          <p className="tg-compose__notice" role="alert">
            {joinClauses(pending.rejected.map((file) => labelled(file.name, file.reason)))}
          </p>
        ) : null}
      </div>
      <ComposerRightSlot
        chatId={chatId}
        barKind={bar.kind}
        replyTo={replyTo}
        showSend={showSend}
        canSend={canSend}
        effectiveCanSubmit={effectiveCanSubmit}
        overLimit={overLimit}
        controller={controller}
        sendFrame={sendFrame}
        onSubmit={submit}
        emojiOpen={emojiOpen}
        emojiRef={emojiRef}
        onCloseEmoji={() => setEmojiOpen(false)}
        onPickEmoji={input.insert}
        onPickCustomEmoji={input.insertCustom}
        onSendSticker={sendSticker}
      />
      <DropZone anchorRef={rootRef} disabled={bar.kind === 'edit'} onFiles={addFiles} />
      {pending.batch.items.length > 0 ? (
        <Suspense fallback={null}>
          <PendingDialog
            pending={pending}
            onCancel={() =>
              pending.clear((leftover) => {
                if (!composerStore.getState().drafts[chatId]?.text) controller.input(leftover)
              })
            }
          />
        </Suspense>
      ) : null}
    </footer>
  )
}
