/**
 * Shared floating overlays rendered above the composer input (Web textarea & native dock):
 * link preview card, @mention autocomplete list, inline format toolbar, and sticker suggestions.
 */
import { lazy, Suspense } from 'react'
import { composerStore, type ComposerBar as ComposerBarState, type Sticker } from '@tg/core'
import type { ComposerController } from './composerController'
import type { ComposerInputHandle } from './useComposerInput'
import type { PendingBatchHandle } from './usePendingBatch'

const MentionPopup = lazy(() => import('./MentionPopup').then((m) => ({ default: m.MentionPopup })))

const ComposerLinkPreview = lazy(() =>
  import('../linkPreview/ComposerLinkPreview').then((m) => ({ default: m.ComposerLinkPreview })),
)
const FormatToolbar = lazy(() => import('./FormatToolbar').then((m) => ({ default: m.FormatToolbar })))
const StickerSuggestions = lazy(() =>
  import('../sticker/suggest/StickerSuggestions').then((m) => ({ default: m.StickerSuggestions })),
)
const PendingDialog = lazy(() => import('./PendingDialog').then((m) => ({ default: m.PendingDialog })))

export interface ComposerOverlaysProps {
  chatId: string
  text: string
  barKind: ComposerBarState['kind']
  canSend: boolean
  mentionListId: string
  input: ComposerInputHandle
  linkSeq?: number
  nativeFloat?: boolean
  onSendSticker(sticker: Sticker): void
  onClearDraft(): void
}

export function ComposerOverlays({
  chatId,
  text,
  barKind,
  canSend,
  mentionListId,
  input,
  linkSeq = 0,
  nativeFloat = false,
  onSendSticker,
  onClearDraft,
}: ComposerOverlaysProps) {
  const mentionOpen = input.mentionCandidates.length > 0
  const selecting = !nativeFloat && input.selection.start !== input.selection.end
  const linkCard =
    barKind !== 'edit' && /https?:\/\//i.test(text) ? (
      <Suspense fallback={null}>
        <ComposerLinkPreview chatId={chatId} text={text} />
      </Suspense>
    ) : null

  return (
    <>
      {linkCard ? nativeFloat ? <div className="tg-compose__native-float">{linkCard}</div> : linkCard : null}
      {mentionOpen ? (
        <Suspense fallback={null}>
          <MentionPopup
            id={mentionListId}
            candidates={input.mentionCandidates}
            activeIndex={input.mentionIndex}
            onPick={input.pickMention}
            onHover={input.setMentionIndex}
          />
        </Suspense>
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
      {barKind === 'edit' || mentionOpen || text.trim() === '' ? null : (
        <Suspense fallback={null}>
          <StickerSuggestions
            draft={text}
            disabled={!canSend}
            onPick={(sticker) => {
              onSendSticker(sticker)
              onClearDraft()
            }}
          />
        </Suspense>
      )}
    </>
  )
}

export function ComposerPendingDialog({
  chatId,
  pending,
  controller,
}: {
  chatId: string
  pending: PendingBatchHandle
  controller: ComposerController
}) {
  if (pending.batch.items.length === 0) return null
  return (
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
  )
}
