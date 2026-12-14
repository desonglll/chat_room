/**
 * The right-hand submit/record control + emoji/sticker popover extracted from `Composer.tsx`
 * so both files stay well below the 350-line size threshold.
 */
import { lazy, Suspense, type RefObject } from 'react'
import type { ClientFrame, Sticker } from '@tg/core'
import { IconButton, Popover } from '@tg/ui'
import type { ComposerController } from './composerController'
import type { PickedCustomEmoji } from '../customEmoji/CustomEmojiGrid'
import { CheckGlyph, MicGlyph, SendGlyph } from './icons'
import { LazyMediaPanel } from '../sticker/LazyMediaPanel'
import { t } from '../../i18n/index'

const ComposerEmojiTab = lazy(() => import('./ComposerEmojiTab').then((m) => ({ default: m.ComposerEmojiTab })))
const SendMenu = lazy(() => import('./SendMenu').then((m) => ({ default: m.SendMenu })))

const RecordModeButton = lazy(() =>
  import('../videoNote/RecordModeButton').then((module) => ({ default: module.RecordModeButton })),
)

export interface ComposerRightSlotProps {
  chatId: string
  barKind: 'none' | 'reply' | 'edit' | 'forward'
  replyTo: string | null
  showSend: boolean
  canSend: boolean
  effectiveCanSubmit: boolean
  overLimit: boolean
  controller: ComposerController
  sendFrame(frame: ClientFrame): boolean
  onSubmit(): void
  emojiOpen: boolean
  emojiRef: RefObject<HTMLButtonElement | null>
  onCloseEmoji(): void
  onPickEmoji(emoji: string): void
  onPickCustomEmoji(emoji: PickedCustomEmoji): void
  onSendSticker(sticker: Sticker): void
}

export function ComposerRightSlot({
  chatId,
  barKind,
  replyTo,
  showSend,
  canSend,
  effectiveCanSubmit,
  overLimit,
  controller,
  sendFrame,
  onSubmit,
  emojiOpen,
  emojiRef,
  onCloseEmoji,
  onPickEmoji,
  onPickCustomEmoji,
  onSendSticker,
}: ComposerRightSlotProps) {
  return (
    <>
      {showSend ? (
        <Suspense
          fallback={
            <IconButton
              label={barKind === 'edit' ? t('w.composer.fadf24') : t('w.composer.1214d6')}
              variant="filled"
              size="lg"
              className="tg-compose__send"
              data-kind={barKind === 'edit' ? 'save' : 'send'}
              disabled={!effectiveCanSubmit || overLimit}
              onClick={onSubmit}
            >
              {barKind === 'edit' ? <CheckGlyph /> : <SendGlyph />}
            </IconButton>
          }
        >
          <SendMenu chatId={chatId} controller={controller} enabled={canSend && barKind !== 'edit'}>
            <IconButton
              label={barKind === 'edit' ? t('w.composer.fadf24') : t('w.composer.1214d6')}
              variant="filled"
              size="lg"
              className="tg-compose__send"
              data-kind={barKind === 'edit' ? 'save' : 'send'}
              disabled={!effectiveCanSubmit || overLimit}
              onClick={onSubmit}
            >
              {barKind === 'edit' ? <CheckGlyph /> : <SendGlyph />}
            </IconButton>
          </SendMenu>
        </Suspense>
      ) : (
        <Suspense
          fallback={
            <IconButton
              label={t('w.composer.recorderLoading')}
              variant="filled"
              size="lg"
              className="tg-compose__send"
              disabled
            >
              <MicGlyph />
            </IconButton>
          }
        >
          <RecordModeButton
            chatId={chatId}
            replyTo={replyTo}
            canSend={canSend}
            sendFrame={sendFrame}
            onSent={() => controller.consumeReply()}
            micGlyph={<MicGlyph />}
            sendGlyph={<SendGlyph />}
          />
        </Suspense>
      )}
      {emojiOpen ? (
        <Popover
          open={emojiOpen}
          onClose={onCloseEmoji}
          anchor={emojiRef}
          insideRefs={[emojiRef]}
          placement="top-start"
          offset={12}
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
                <ComposerEmojiTab onPick={onPickEmoji} onPickCustom={onPickCustomEmoji} />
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
    </>
  )
}
