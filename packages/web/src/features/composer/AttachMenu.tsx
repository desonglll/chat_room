/**
 * The paperclip: a menu of attachment kinds. Photo/video and file open the native file
 * picker; «投票» opens TG-406's creation dialog (lazy: the poll form only loads when used);
 * «联系人» opens TG-410's friend picker; «位置» opens TG-407's share dialog (both lazy).
 */
import { lazy, Suspense, useEffect, useRef, useState, type ChangeEvent } from 'react'
import type { MenuItem } from '@tg/ui'
import { IconButton, Menu } from '@tg/ui'
import { ContactGlyph, FileGlyph, LocationGlyph, PaperclipGlyph, PhotoGlyph, PollGlyph } from './icons'
import { t } from '../../i18n/index'

export interface AttachMenuProps {
  disabled?: boolean
  /** The chat a poll is created in; without it the «投票» entry stays disabled. */
  chatId?: string | undefined
  /** `asFiles`: picked through «文件», sent without photo/video treatment. */
  onFiles(files: File[], asFiles: boolean): void
  /** Incremented by the native composer bar's paperclip button to toggle the menu. */
  externalToggleSeq?: number
  /** Placement override when anchored to the native dock (bottom-left). */
  placement?: 'top-start' | 'top-end'
  /** Hide the DOM trigger button when the native bar renders the paperclip. */
  hideTrigger?: boolean
}

const PollCreateDialog = lazy(() => import('../poll/PollCreateDialog'))
// TG-410: the friend picker loads only when «联系人» is used.
const ContactPickerDialog = lazy(() => import('../contact/ContactPickerDialog'))
// TG-407: the location dialog loads only when «位置» is used.
const ShareLocationDialog = lazy(() => import('../location/ShareLocationDialog'))

export function AttachMenu({
  disabled = false,
  chatId,
  onFiles,
  externalToggleSeq = 0,
  placement = 'top-end',
  hideTrigger = false,
}: AttachMenuProps) {
  const [open, setOpen] = useState(false)
  const [pollOpen, setPollOpen] = useState(false)
  const [contactOpen, setContactOpen] = useState(false)
  const [locationOpen, setLocationOpen] = useState(false)
  const triggerRef = useRef<HTMLButtonElement>(null)
  const mediaInput = useRef<HTMLInputElement>(null)
  const fileInput = useRef<HTMLInputElement>(null)
  const lastSeqRef = useRef(externalToggleSeq)

  useEffect(() => {
    if (externalToggleSeq !== lastSeqRef.current) {
      lastSeqRef.current = externalToggleSeq
      if (!disabled) setOpen((value) => !value)
    }
  }, [externalToggleSeq, disabled])

  const items: MenuItem[] = [
    { id: 'media', label: t('w.composer.ad02cb'), icon: <PhotoGlyph />, onSelect: () => mediaInput.current?.click() },
    { id: 'file', label: t('w.composer.49deaf'), icon: <FileGlyph />, onSelect: () => fileInput.current?.click() },
    chatId
      ? {
          id: 'location',
          label: t('w.composer.88c344'),
          icon: <LocationGlyph />,
          separatorBefore: true,
          onSelect: () => setLocationOpen(true),
        }
      : {
          id: 'location',
          label: t('w.composer.88c344'),
          icon: <LocationGlyph />,
          disabled: true,
          separatorBefore: true,
        },
    chatId
      ? { id: 'poll', label: t('w.composer.ad7aca'), icon: <PollGlyph />, onSelect: () => setPollOpen(true) }
      : { id: 'poll', label: t('w.composer.ad7aca'), icon: <PollGlyph />, disabled: true },
    chatId
      ? { id: 'contact', label: t('w.composer.2425bd'), icon: <ContactGlyph />, onSelect: () => setContactOpen(true) }
      : { id: 'contact', label: t('w.composer.2425bd'), icon: <ContactGlyph />, disabled: true },
  ]

  const pick = (asFiles: boolean) => (event: ChangeEvent<HTMLInputElement>) => {
    const files = Array.from(event.target.files ?? [])
    event.target.value = '' // picking the same file again must fire change again
    if (files.length > 0) onFiles(files, asFiles)
  }

  return (
    <>
      {hideTrigger ? (
        <button
          ref={triggerRef}
          type="button"
          tabIndex={-1}
          aria-hidden="true"
          className="tg-compose__native-anchor tg-compose__native-anchor--attach"
        />
      ) : (
        <IconButton
          ref={triggerRef}
          label={t('w.composer.dba9e8')}
          className="tg-compose__tool"
          disabled={disabled}
          aria-haspopup="menu"
          aria-expanded={open}
          onClick={() => setOpen((value) => !value)}
        >
          <PaperclipGlyph />
        </IconButton>
      )}
      <Menu
        open={open}
        onClose={() => setOpen(false)}
        anchor={triggerRef}
        triggerRef={triggerRef}
        placement={placement}
        offset={8}
        items={items}
        aria-label={t('w.composer.6855b8')}
      />
      <input ref={mediaInput} type="file" accept="image/*,video/*" multiple hidden onChange={pick(false)} />
      <input ref={fileInput} type="file" multiple hidden onChange={pick(true)} />
      {contactOpen && chatId ? (
        <Suspense fallback={null}>
          <ContactPickerDialog chatId={chatId} onClose={() => setContactOpen(false)} />
        </Suspense>
      ) : null}
      {locationOpen && chatId ? (
        <Suspense fallback={null}>
          <ShareLocationDialog chatId={chatId} onClose={() => setLocationOpen(false)} />
        </Suspense>
      ) : null}
      {pollOpen && chatId ? (
        <Suspense fallback={null}>
          <PollCreateDialog open chatId={chatId} onClose={() => setPollOpen(false)} />
        </Suspense>
      ) : null}
    </>
  )
}
