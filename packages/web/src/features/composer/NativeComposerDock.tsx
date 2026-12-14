/**
 * Floating dock rendered above the native iOS/Android `EchoNativeComposer` bar.
 * Keeps every rich Web overlay (@mention autocomplete, link preview, sticker suggestions,
 * AttachMenu, Emoji/Sticker panel, silent/scheduled Send menu, and PendingDialog)
 * anchored flush above the native bar with zero duplicate input chrome.
 */
import { lazy, Suspense, useEffect, useRef, useState, type RefObject } from 'react'
import './nativeComposerDock.css'
import type { ComposerBar as ComposerBarState, Sticker, TextSelection } from '@tg/core'
import { Menu, Popover, type MenuItem } from '@tg/ui'
import { t } from '../../i18n/index'
import { scheduledActions } from '../scheduled/useScheduled'
import { scheduledErrorText } from '../scheduled/scheduledActions'
import { LazyMediaPanel } from '../sticker/LazyMediaPanel'
import { AttachMenu } from './AttachMenu'
import type { ComposerController } from './composerController'
import { ComposerOverlays } from './ComposerOverlays'
import { BellOffGlyph, CalendarGlyph } from './icons'
import { useNativeComposerBridge, type NativeComposerBridgeState } from './useNativeComposerBridge'
import type { ComposerInputHandle } from './useComposerInput'

const ComposerEmojiTab = lazy(() => import('./ComposerEmojiTab').then((m) => ({ default: m.ComposerEmojiTab })))
const ScheduleDialog = lazy(() =>
  import('../scheduled/ScheduleDialog').then((module) => ({ default: module.ScheduleDialog })),
)

export interface NativeComposerDockProps {
  rootRef: RefObject<HTMLElement | null>
  chatId: string
  text: string
  bar: ComposerBarState
  canSend: boolean
  mentionListId: string
  input: ComposerInputHandle
  onFiles(files: File[], asFiles: boolean): void
  native: NativeComposerBridgeState
  emojiOpen: boolean
  onCloseEmoji(): void
  onSendSticker(sticker: Sticker): void
  controller: ComposerController
  notices: readonly string[]
}

export function NativeComposerDock({
  rootRef,
  chatId,
  text,
  bar,
  canSend,
  mentionListId,
  input,
  onFiles,
  native,
  emojiOpen,
  onCloseEmoji,
  onSendSticker,
  controller,
  notices,
}: NativeComposerDockProps) {
  const emojiAnchorRef = useRef<HTMLButtonElement>(null)
  const sendAnchorRef = useRef<HTMLButtonElement>(null)
  const [scheduling, setScheduling] = useState(false)

  const sendMenuItems: MenuItem[] = [
    {
      id: 'schedule',
      label: t('w.composer.a0974f'),
      icon: <CalendarGlyph />,
      disabled: controller.schedulePayload() === null,
      onSelect: () => setScheduling(true),
    },
    { id: 'silent', label: t('w.composer.da1baa'), icon: <BellOffGlyph />, onSelect: () => controller.submitSilent() },
  ]

  const confirmSchedule = async (at: Date, silent: boolean) => {
    const payload = controller.schedulePayload()
    if (!payload) throw new Error(t('w.composer.fe87c8'))
    try {
      await scheduledActions.schedule(chatId, { ...payload, at, silent })
    } catch (caught) {
      throw new Error(scheduledErrorText(caught))
    }
    controller.scheduled()
  }

  return (
    <footer className="tg-compose tg-compose--native-dock" ref={rootRef} data-mode={bar.kind}>
      <ComposerOverlays
        chatId={chatId}
        text={text}
        barKind={bar.kind}
        canSend={canSend}
        mentionListId={mentionListId}
        input={input}
        nativeFloat
        onSendSticker={onSendSticker}
        onClearDraft={() => controller.input('')}
      />
      {notices.map((msg, idx) => (
        <p key={idx} className="tg-compose__notice tg-compose__notice--native" role="alert">
          {msg}
        </p>
      ))}
      {bar.kind !== 'edit' ? (
        <AttachMenu
          chatId={chatId}
          onFiles={onFiles}
          externalToggleSeq={native.attachSeq}
          placement="top-start"
          hideTrigger
        />
      ) : null}
      <button
        ref={emojiAnchorRef}
        type="button"
        tabIndex={-1}
        aria-hidden="true"
        className="tg-compose__native-anchor tg-compose__native-anchor--emoji"
      />
      <button
        ref={sendAnchorRef}
        type="button"
        tabIndex={-1}
        aria-hidden="true"
        className="tg-compose__native-anchor tg-compose__native-anchor--send"
      />
      {emojiOpen ? (
        <Popover
          open={emojiOpen}
          onClose={onCloseEmoji}
          anchor={emojiAnchorRef}
          insideRefs={[emojiAnchorRef]}
          placement="top"
          offset={6}
          surface="panel"
          focus="none"
          role="dialog"
          aria-label={t('w.composer.fecd66')}
          className="tg-compose__emoji-popover"
        >
          <LazyMediaPanel
            chatId={chatId}
            emoji={
              <Suspense fallback={null}>
                <ComposerEmojiTab onPick={input.insert} onPickCustom={input.insertCustom} />
              </Suspense>
            }
            canSend={canSend}
            onSendSticker={(sticker) => {
              onSendSticker(sticker)
              onCloseEmoji()
            }}
            onClose={onCloseEmoji}
          />
        </Popover>
      ) : null}
      <Menu
        open={native.sendMenuOpen}
        onClose={native.closeSendMenu}
        anchor={sendAnchorRef}
        triggerRef={sendAnchorRef}
        placement="top-end"
        offset={6}
        items={sendMenuItems}
        aria-label={t('w.composer.53ab68')}
      />
      {scheduling ? (
        <Suspense fallback={null}>
          <ScheduleDialog
            open
            title={t('w.composer.a0974f')}
            allowSilent
            onClose={() => setScheduling(false)}
            onConfirm={confirmSchedule}
          />
        </Suspense>
      ) : null}
    </footer>
  )
}

export interface NativeComposerHostProps {
  rootRef: RefObject<HTMLElement | null>
  chatId: string
  text: string
  placeholder: string
  bar: ComposerBarState
  canSend: boolean
  canEdit: boolean
  overLimit: boolean
  charCounter: string
  hasPendingFiles: boolean
  mentionListId: string
  input: ComposerInputHandle
  onFiles(files: File[], asFiles: boolean): void
  emojiOpen: boolean
  onToggleEmoji(): void
  onCloseEmoji(): void
  onSend(): void
  onSendSticker(sticker: Sticker): void
  onCancelBar(): void
  onJumpTo(messageId: string): void
  controller: ComposerController
  notices: readonly string[]
  onActiveChange(active: boolean): void
}

export function NativeComposerHost(props: NativeComposerHostProps) {
  const native = useNativeComposerBridge({
    hasPendingFiles: props.hasPendingFiles,
    chatId: props.chatId,
    text: props.text,
    placeholder: props.placeholder,
    bar: props.bar,
    canSend: props.canSend,
    canEdit: props.canEdit,
    overLimit: props.overLimit,
    charCounter: props.charCounter,
    emojiOpen: props.emojiOpen,
    onTextChange: (nextText: string, sel: TextSelection) => {
      if (nextText !== props.text) props.input.onChange(nextText)
      props.input.syncExternalSelection(sel)
    },
    onSend: props.onSend,
    onToggleEmoji: props.onToggleEmoji,
    onCloseEmoji: props.onCloseEmoji,
    onCancelBar: props.onCancelBar,
    onJumpTo: props.onJumpTo,
  })

  useEffect(() => {
    props.onActiveChange(native.active)
  }, [native.active, props.onActiveChange])

  if (!native.active) return null
  return (
    <NativeComposerDock
      rootRef={props.rootRef}
      chatId={props.chatId}
      text={props.text}
      bar={props.bar}
      canSend={props.canSend}
      mentionListId={props.mentionListId}
      input={props.input}
      onFiles={props.onFiles}
      native={native}
      emojiOpen={props.emojiOpen}
      onCloseEmoji={props.onCloseEmoji}
      onSendSticker={props.onSendSticker}
      controller={props.controller}
      notices={props.notices}
    />
  )
}
