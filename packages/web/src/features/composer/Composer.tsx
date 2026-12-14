/**
 * TG-104/OP-205 — Telegram-parity composer: emoji, auto-growing textarea (reply/edit/forward
 * bar, @mention list, format toolbar, link preview), attach menu, and send ↔ voice button.
 */
import { lazy, Suspense, useCallback, useEffect, useId, useMemo, useRef, useState } from 'react'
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
const AttachMenu = lazy(() => import('./AttachMenu').then((m) => ({ default: m.AttachMenu })))
import { nextReplyTarget } from '../shortcuts/keymap'
import { ComposerBar } from './ComposerBar'
import { ComposerRightSlot } from './ComposerRightSlot'
import type { ComposerSessionApi } from './composerController'
import { handleComposerPaste, isTouchPhoneDevice } from './composerPaste'
import { isNativeApp } from '../../app/native/detect'
import { supportsNativeComposer } from '../../app/native/nativeComposer'
const NativeComposerHost = lazy(() => import('./NativeComposerDock').then((m) => ({ default: m.NativeComposerHost })))
import { SmileGlyph } from './icons'
import { aiInsightStore } from '../aiIntelligence/aiIntelligenceApi'
import { ComposerOverlays, ComposerPendingDialog } from './ComposerOverlays'
import { useComposerController } from './useComposerController'
import { useComposerEffects } from './useComposerEffects'
import { useComposerInput } from './useComposerInput'
import { usePendingBatch } from './usePendingBatch'
import { stickerLibrary } from '../sticker/stickerLibrary'
import { t } from '../../i18n/index'
import { useForwardNotice } from './forwardNotice'
import { lastOwnMessageId, replyableIds } from './composerTimeline'

const ScheduledEntry = lazy(() => import('./ScheduledEntry').then((m) => ({ default: m.ScheduledEntry })))
const DropZone = lazy(() => import('./DropZone').then((m) => ({ default: m.DropZone })))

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
  const [nativeActive, setNativeActive] = useState(() => supportsNativeComposer())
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
    onProgrammaticTextChange: (next, caret) => {
      if (!isNativeApp()) return
      void import('../../app/native/nativeComposer').then((m) => m.setNativeComposerText(next, caret.start, caret.end))
    },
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

  const sendSticker = (sticker: Sticker) => {
    if (!canSend) return
    void stickerLibrary().send({ chatId, sticker, replyTo })
    controller.consumeReply()
  }

  const charCount = [...text].length
  const overLimit = charCount > MAX_MESSAGE_CHARS
  const showCounter = charCount >= COUNTER_THRESHOLD
  const counterCopy = showCounter
    ? overLimit
      ? t('w.ux.charsOver', charCount - MAX_MESSAGE_CHARS)
      : t('w.ux.charsLeft', MAX_MESSAGE_CHARS - charCount)
    : ''
  const hasPayload = text.trim() !== '' || bar.kind === 'forward'
  const showSend = hasPayload || bar.kind === 'edit'
  const calc = !edit && ARITHMETIC.test(text) ? evaluateArithmeticExpression(text) : null
  const mentionOpen = input.mentionCandidates.length > 0
  const enterKeyHint = isTouchPhoneDevice() || sendShortcut === 'shift-enter' ? 'enter' : 'send'
  const placeholder = edit ? t('w.composer.4c92ed') : t('w.composer.ae4564')
  const notices = [
    forwardNotice,
    input.calcError,
    pending.rejected.length > 0 && pending.batch.items.length === 0
      ? joinClauses(pending.rejected.map((file) => labelled(file.name, file.reason)))
      : '',
  ].filter((msg): msg is string => Boolean(msg))

  const nativeHost = isNativeApp() ? (
    <Suspense fallback={null}>
      <NativeComposerHost
      rootRef={rootRef}
      chatId={chatId}
      text={text}
      placeholder={placeholder}
      bar={bar}
      canSend={canSend}
      canEdit={canEdit ?? canSend}
      overLimit={overLimit}
      charCounter={counterCopy}
      hasPendingFiles={pending.batch.items.length > 0}
      mentionListId={mentionListId}
      input={input}
      onFiles={addFiles}
      emojiOpen={emojiOpen}
      onToggleEmoji={() => setEmojiOpen((open) => !open)}
      onCloseEmoji={() => setEmojiOpen(false)}
      onSend={submit}
      onSendSticker={sendSticker}
      onCancelBar={() => controller.cancel()}
      onJumpTo={(messageId) => void jumpInChat(chatId, messageId)}
      controller={controller}
      notices={notices}
      onActiveChange={setNativeActive}
    />
    </Suspense>
  ) : null

  if (nativeActive) return nativeHost

  return (
    <>
      {nativeHost}
      <footer className="tg-compose" ref={rootRef} data-mode={bar.kind}>
        <div className="tg-compose__field">
          <ComposerBar
            chatId={chatId}
            bar={bar}
            onCancel={() => controller.cancel()}
            onJumpTo={(id) => void jumpInChat(chatId, id)}
          />
          <ComposerOverlays
            chatId={chatId}
            text={text}
            barKind={bar.kind}
            canSend={canSend}
            mentionListId={mentionListId}
            input={input}
            linkSeq={linkSeq}
            onSendSticker={sendSticker}
            onClearDraft={() => controller.input('')}
          />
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
              aria-activedescendant={mentionOpen ? `${mentionListId}-opt-${input.mentionIndex}` : undefined}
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
              onPaste={(event) =>
                handleComposerPaste(event, {
                  editing: bar.kind === 'edit',
                  textarea: input.textareaRef.current,
                  onFiles: addFiles,
                  onWrapLink: (url) => input.format('link', url),
                })
              }
            />
            {showCounter ? (
              <span className="tg-compose__counter" data-over={overLimit || undefined} aria-live="polite">
                {counterCopy}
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
            <IconButton label="AI 智能建议与改写" className="tg-compose__tool" onClick={() => aiInsightStore.getState().toggleComposerAssist(chatId)}>
              <span aria-hidden="true" style={{ fontSize: 16, lineHeight: 1 }}>✨</span>
            </IconButton>
            {bar.kind !== 'edit' && <Suspense fallback={null}><AttachMenu chatId={chatId} onFiles={addFiles} /></Suspense>}
          </div>
          {notices.map((msg, idx) => (
            <p key={idx} className="tg-compose__notice" role="alert">
              {msg}
            </p>
          ))}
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
        <Suspense fallback={null}>
          <DropZone anchorRef={rootRef} disabled={bar.kind === 'edit'} onFiles={addFiles} />
        </Suspense>
        <ComposerPendingDialog chatId={chatId} pending={pending} controller={controller} />
      </footer>
    </>
  )
}
