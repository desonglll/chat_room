/**
 * A chat row with its archive affordances (TG-502): the context menu (right click, touch
 * long-press, Shift+F10) and the touch swipe-left gesture. Both call the same `onToggleArchive`.
 */
import type { ReactNode } from 'react'
import type { MenuItem } from '@tg/ui'
import { ContextMenu } from '@tg/ui'
import { ChatListIcon } from './chatListIcons'
import { SwipeArchive } from './SwipeArchive'
import { t } from '../../i18n/index'

export interface ArchivableChatRowProps {
  archived: boolean
  pinned?: boolean
  muted?: boolean
  /** The avatar-only sidebar column: menu yes, swipe no (it is a desktop layout). */
  collapsed: boolean
  onToggleArchive: () => void
  onTogglePin?: (() => void) | undefined
  onToggleMute?: (() => void) | undefined
  onEditAlias?: (() => void) | undefined
  children: ReactNode
}

export function archiveMenuItems(
  archived: boolean,
  onToggleArchive: () => void,
  extra: {
    pinned?: boolean | undefined
    muted?: boolean | undefined
    onTogglePin?: (() => void) | undefined
    onToggleMute?: (() => void) | undefined
    onEditAlias?: (() => void) | undefined
  } = {},
): MenuItem[] {
  const items: MenuItem[] = []
  if (extra.onTogglePin && !archived) {
    const label = extra.pinned ? t('w.ux.unpinChat') : t('w.ux.pinChat')
    items.push({
      id: extra.pinned ? 'unpin' : 'pin',
      label,
      textValue: label,
      icon: <ChatListIcon name="pin" size={20} />,
      onSelect: extra.onTogglePin,
    })
  }
  if (extra.onToggleMute) {
    const label = extra.muted ? t('w.ux.unmuteChat') : t('w.ux.muteChat')
    items.push({
      id: extra.muted ? 'unmute' : 'mute',
      label,
      textValue: label,
      icon: <ChatListIcon name="muted" size={20} />,
      onSelect: extra.onToggleMute,
    })
  }
  if (extra.onEditAlias) {
    const label = t('w.ux.editAlias')
    items.push({
      id: 'alias',
      label,
      textValue: label,
      icon: <ChatListIcon name="edit" size={20} />,
      onSelect: extra.onEditAlias,
    })
  }
  items.push({
    id: archived ? 'unarchive' : 'archive',
    label: archived ? t('w.chatList.18362b') : t('w.chatList.ddfde7'),
    textValue: archived ? t('w.chatList.18362b') : t('w.chatList.ddfde7'),
    icon: <ChatListIcon name={archived ? 'unarchive' : 'archive'} size={20} />,
    onSelect: onToggleArchive,
  })
  return items
}

export function ArchivableChatRow({
  archived,
  pinned,
  muted,
  collapsed,
  onToggleArchive,
  onTogglePin,
  onToggleMute,
  onEditAlias,
  children,
}: ArchivableChatRowProps) {
  return (
    <ContextMenu
      items={archiveMenuItems(archived, onToggleArchive, { pinned, muted, onTogglePin, onToggleMute, onEditAlias })}
      aria-label={t('w.chatList.591f88')}
      className="tg-chatrow-menu"
    >
      <SwipeArchive archived={archived} onCommit={onToggleArchive} disabled={collapsed}>
        {children}
      </SwipeArchive>
    </ContextMenu>
  )
}
