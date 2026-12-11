/** Minimal "new group" modal: one title field, one action. Password/type UI is M1/M2. */
import type { FormEvent } from 'react'
import { useEffect, useState } from 'react'
import type { Chat, SocialUser } from '@tg/core'
import { ApiError, chatListStore, createSocialApi } from '@tg/core'
import { Avatar, Button, Modal, TextField } from '@tg/ui'
import { apiClient } from '../../app/client'
import { createNewChat } from './chatListController'
import { t } from '../../i18n/index'

export interface NewChatDialogProps {
  open: boolean
  onClose: () => void
  token: string
  onCreated: (chat: Chat) => void
}

export function NewChatDialog({ open, onClose, token, onCreated }: NewChatDialogProps) {
  const [title, setTitle] = useState('')
  const [description, setDescription] = useState('')
  const [emoji, setEmoji] = useState('')
  const [friends, setFriends] = useState<SocialUser[]>([])
  const [selected, setSelected] = useState<Set<string>>(new Set())
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)

  useEffect(() => {
    if (!open) {
      setTitle('')
      setDescription('')
      setEmoji('')
      setSelected(new Set())
      setError('')
      return
    }
    if (!token) return
    const social = createSocialApi(apiClient, () => token)
    void social.friends().then(setFriends, () => {})
  }, [open, token])

  const toggleFriend = (username: string) => {
    setSelected((prev) => {
      const next = new Set(prev)
      if (next.has(username)) next.delete(username)
      else next.add(username)
      return next
    })
  }

  async function submit(event: FormEvent) {
    event.preventDefault()
    const trimmed = title.trim()
    if (!trimmed || busy) return
    setBusy(true)
    setError('')
    try {
      const chat = await createNewChat({ client: apiClient, token, store: chatListStore }, trimmed, {
        ...(description.trim() ? { description: description.trim() } : {}),
        ...(emoji.trim() ? { avatar_emoji: emoji.trim() } : {}),
        ...(selected.size > 0 ? { member_usernames: [...selected] } : {}),
      })
      setTitle('')
      onCreated(chat)
    } catch (failure) {
      setError(failure instanceof ApiError && failure.status === 409 ? t('w.chatList.448caf') : t('w.chatList.63598d'))
    } finally {
      setBusy(false)
    }
  }

  return (
    <Modal open={open} onClose={onClose} title={t('w.chatList.07285a')} size="sm">
      <form className="tg-new-chat" onSubmit={submit} style={{ display: 'flex', flexDirection: 'column', gap: '12px' }}>
        <TextField
          label={t('w.chatList.acb902')}
          value={title}
          onChange={(event) => setTitle(event.target.value)}
          error={error || undefined}
          maxLength={80}
          required
          fullWidth
          autoFocus
        />
        <TextField
          label={t('w.invites.groupDescPlaceholder')}
          value={description}
          onChange={(event) => setDescription(event.target.value)}
          multiline
          rows={2}
          maxLength={300}
          fullWidth
        />
        <TextField
          label={t('w.invites.groupEmojiPlaceholder')}
          value={emoji}
          onChange={(event) => setEmoji(event.target.value)}
          maxLength={8}
          fullWidth
        />
        {friends.length > 0 ? (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '6px' }}>
            <span style={{ fontSize: '12px', color: 'var(--tg-text-secondary)' }}>
              {t('w.invites.selectInitialMembers')}
            </span>
            <div
              style={{ maxHeight: '160px', overflowY: 'auto', display: 'flex', flexDirection: 'column', gap: '4px' }}
            >
              {friends.map((f) => {
                const checked = selected.has(f.username)
                return (
                  <label
                    key={f.id}
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      gap: '8px',
                      padding: '4px 6px',
                      borderRadius: '8px',
                      cursor: 'pointer',
                    }}
                  >
                    <input type="checkbox" checked={checked} onChange={() => toggleFriend(f.username)} />
                    <Avatar
                      label={f.remark || f.display_name || f.username}
                      initials={f.avatar_emoji || undefined}
                      size="sm"
                    />
                    <span style={{ fontSize: '13px' }}>
                      {f.remark || f.display_name || f.username} <small style={{ opacity: 0.7 }}>@{f.username}</small>
                    </span>
                  </label>
                )
              })}
            </div>
          </div>
        ) : null}
        <Button type="submit" loading={busy} fullWidth>
          {t('w.chatList.fcbd09')}
        </Button>
      </form>
    </Modal>
  )
}
