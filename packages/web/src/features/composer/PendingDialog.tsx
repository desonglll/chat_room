/**
 * Telegram's «发送 3 张图片» dialog: previews of every pending file (thumbnails for
 * photos/videos, a file row otherwise), per-item remove and progress, one caption for
 * the batch, «以文件形式发送», and send. Enter in the caption sends.
 */
import { useLayoutEffect, useRef, type ClipboardEvent } from 'react'
import type { PendingAttachment } from '@tg/core'
import { joinClauses, labelled, pendingBatchTitle, settingsStore } from '@tg/core'
import { Button, Checkbox, Modal } from '@tg/ui'
import { useStore } from 'zustand/react'
import { CloseGlyph, FileGlyph } from './icons'
import type { PendingBatchHandle } from './usePendingBatch'
import { extractPastedFiles, isTouchPhoneDevice } from './composerPaste'
import { t } from '../../i18n/index'

export interface PendingDialogProps {
  pending: PendingBatchHandle
  onCancel?: (() => void) | undefined
}

const SAFARI_IME_GRACE_MS = 80

const sizeLabel = (bytes: number) => {
  if (bytes < 1024) return `${bytes} B`
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`
  return `${(bytes / 1024 / 1024).toFixed(1)} MB`
}

function uploadStageLabel(progress: number): string {
  if (progress >= 96 && progress < 100) return t('w.upload.processing')
  return t('w.upload.uploadingPct', Math.max(0, Math.min(100, progress)))
}

function PendingItem({ item, pending }: { item: PendingAttachment<File>; pending: PendingBatchHandle }) {
  const visual = item.kind === 'photo' || item.kind === 'video'
  const uploadedBytes = Math.round((item.size * Math.max(0, Math.min(100, item.progress))) / 100)
  return (
    <li className="tg-compose__pending-item" data-kind={item.kind} data-status={item.status}>
      {visual ? (
        item.kind === 'photo' ? (
          <img className="tg-compose__pending-thumb" src={pending.previewUrl(item)} alt={item.name} />
        ) : (
          <video className="tg-compose__pending-thumb" src={pending.previewUrl(item)} muted aria-label={item.name} />
        )
      ) : (
        <span className="tg-compose__pending-file">
          <span className="tg-compose__pending-file-icon">
            <FileGlyph />
          </span>
          <span className="tg-compose__pending-file-text">
            <span className="tg-compose__pending-file-name">{item.name}</span>
            <span className="tg-compose__pending-file-size">
              {item.status === 'uploading'
                ? `${uploadStageLabel(item.progress)} · ${sizeLabel(uploadedBytes)} / ${sizeLabel(item.size)}`
                : sizeLabel(item.size)}
            </span>
          </span>
        </span>
      )}
      {item.status === 'uploading' ? (
        <>
          {visual ? (
            <span className="tg-compose__pending-overlay" aria-live="polite">
              <span className="tg-compose__pending-pct">{uploadStageLabel(item.progress)}</span>
            </span>
          ) : null}
          <progress
            className="tg-compose__pending-progress"
            max={100}
            value={item.progress}
            aria-label={t('w.composer.211354')}
          />
        </>
      ) : null}
      {item.status === 'failed' ? (
        <span className="tg-compose__pending-error" role="alert">
          {item.error}
        </span>
      ) : null}
      {item.status === 'ready' || item.status === 'failed' ? (
        <button
          type="button"
          className="tg-compose__pending-remove"
          aria-label={t('w.composer.6a13fa', item.name)}
          disabled={pending.sending}
          onClick={() => pending.remove(item.id)}
        >
          <CloseGlyph size={16} />
        </button>
      ) : null}
    </li>
  )
}

export function PendingDialog({ pending, onCancel }: PendingDialogProps) {
  const { batch } = pending
  const open = batch.items.length > 0
  const retry = batch.items.some((item) => item.status === 'failed')
  const activeUpload = batch.items.find((item) => item.status === 'uploading')
  const hasVisualMedia = batch.items.some((item) => item.kind === 'photo' || item.kind === 'video')
  const sendShortcut = useStore(settingsStore, (state) => state.sendShortcut)
  const captionRef = useRef<HTMLTextAreaElement>(null)
  const fileInputRef = useRef<HTMLInputElement>(null)
  const composingRef = useRef(false)
  const compositionEndedAt = useRef(0)

  useLayoutEffect(() => {
    const el = captionRef.current
    if (!el) return
    el.style.height = 'auto'
    el.style.height = `${el.scrollHeight}px`
  }, [batch.caption, open])

  const closeDialog = () => {
    if (onCancel) onCancel()
    else pending.clear()
  }

  const onPaste = (event: ClipboardEvent<HTMLElement>) => {
    const files = extractPastedFiles(event.clipboardData)
    if (files.length === 0) return
    event.preventDefault()
    pending.add(files)
  }

  return (
    <Modal
      open={open}
      onClose={() => {
        if (!pending.sending) closeDialog()
      }}
      title={pendingBatchTitle(batch)}
      size="md"
      initialFocusRef={captionRef}
      className="tg-compose__pending"
      footer={
        <>
          <input
            ref={fileInputRef}
            type="file"
            multiple
            hidden
            onChange={(event) => {
              const picked = Array.from(event.target.files ?? [])
              if (picked.length > 0) pending.add(picked)
              event.target.value = ''
            }}
          />
          <Button
            variant="text"
            disabled={pending.sending}
            onClick={() => fileInputRef.current?.click()}
            className="tg-compose__pending-add"
          >
            + {t('w.ux.addMoreFiles')}
          </Button>
          <Button variant="text" onClick={closeDialog}>
            {t('w.composer.4d0b46')}
          </Button>
          <Button variant="filled" loading={pending.sending} onClick={() => void pending.send()}>
            {pending.sending && activeUpload
              ? uploadStageLabel(activeUpload.progress)
              : retry
                ? t('w.composer.e2d53a')
                : t('w.composer.1214d6')}
          </Button>
        </>
      }
    >
      <div onPaste={onPaste}>
        <ul className="tg-compose__pending-list" aria-label={t('w.composer.278a4b')}>
          {batch.items.map((item) => (
            <PendingItem key={item.id} item={item} pending={pending} />
          ))}
        </ul>
        {pending.rejected.length > 0 ? (
          <p className="tg-compose__pending-rejected" role="status">
            {joinClauses(pending.rejected.map((file) => labelled(file.name, file.reason)))}
          </p>
        ) : null}
        {hasVisualMedia ? (
          <Checkbox
            checked={batch.sendAsFiles}
            onCheckedChange={pending.setSendAsFiles}
            disabled={pending.sending}
            label={t('w.composer.e02394')}
          />
        ) : null}
        <textarea
          ref={captionRef}
          rows={1}
          className="tg-compose__pending-caption"
          value={batch.caption}
          placeholder={t('w.composer.812512')}
          aria-label={t('w.composer.26670d')}
          enterKeyHint={isTouchPhoneDevice() || sendShortcut === 'shift-enter' ? 'enter' : 'send'}
          maxLength={4096}
          disabled={pending.sending}
          onChange={(event) => pending.setCaption(event.target.value)}
          onCompositionStart={() => {
            composingRef.current = true
          }}
          onCompositionEnd={() => {
            composingRef.current = false
            compositionEndedAt.current = performance.now()
          }}
          onKeyDown={(event) => {
            const native = event.nativeEvent
            const composing =
              composingRef.current ||
              native.isComposing ||
              native.keyCode === 229 ||
              performance.now() - compositionEndedAt.current < SAFARI_IME_GRACE_MS
            if (composing || event.key !== 'Enter' || event.altKey) return
            const hasMod = event.ctrlKey || event.metaKey
            const shouldSend = hasMod
              ? !event.shiftKey
              : !isTouchPhoneDevice() && sendShortcut === 'enter' && !event.shiftKey
            if (shouldSend) {
              event.preventDefault()
              void pending.send()
            }
          }}
        />
      </div>
    </Modal>
  )
}
