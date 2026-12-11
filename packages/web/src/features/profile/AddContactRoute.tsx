/**
 * TG-511 `/add/:username` — where a scanned profile QR code lands: the account's card and
 * «添加好友» (or «发消息» when you are already friends).
 */
import { useEffect, useState } from 'react'
import { useNavigate, useParams } from 'react-router-dom'
import { ApiError, authStore, chatListStore, selectToken } from '@tg/core'
import type { ConversationSummary } from '@tg/core'
import { Avatar, Button } from '@tg/ui'
import { apiClient } from '../../app/client'
import { MobileBackButton } from '../shell/MobileBackButton'
import { showToast } from '../../app/toast'
import { profileApi, type FoundUser } from './profileApi'
import { t } from '../../i18n/index'

export function AddContactRoute() {
  const { username = '' } = useParams()
  const navigate = useNavigate()
  const [user, setUser] = useState<FoundUser | null | undefined>(undefined)
  const [busy, setBusy] = useState(false)
  const [note, setNote] = useState('')

  useEffect(() => {
    let alive = true
    setUser(undefined)
    setNote('')
    profileApi.findByUsername(username).then(
      (found) => alive && setUser(found),
      () => alive && setUser(null),
    )
    return () => {
      alive = false
    }
  }, [username])

  if (user === undefined) return <div className="tg-add-contact" aria-busy="true" />
  if (user === null) {
    return (
      <div className="tg-add-contact">
        <p className="tg-add-contact__hint">
          {t('w.profile.57811c')}
          {username}
        </p>
      </div>
    )
  }

  const openChat = async () => {
    if (busy) return
    setBusy(true)
    const token = selectToken(authStore.getState())
    try {
      const summary = await apiClient.json<ConversationSummary>('POST', '/api/direct-chats', {
        ...(token ? { token } : {}),
        body: { user_id: user.id },
      })
      const existing = chatListStore.getState().conversations
      if (!existing.some((c) => c.room_id === summary.room_id)) {
        chatListStore.getState().setConversations([summary, ...existing])
      }
      void navigate(`/chat/${encodeURIComponent(summary.room_id)}`)
    } catch {
      setNote(t('w.profile.ab0e25'))
    } finally {
      setBusy(false)
    }
  }

  const sendFriend = async () => {
    if (busy) return
    setBusy(true)
    setNote('')
    try {
      await profileApi.addFriend(user.id)
      setUser({ ...user, relationship: 'outgoing' })
      setNote(t('w.profile.b2af4e'))
      showToast(t('w.invites.sentToast'), 'success')
    } catch (error) {
      const msg = error instanceof ApiError && error.status === 429 ? t('w.invites.rateLimited') : t('w.profile.79ff65')
      setNote(msg)
      showToast(msg, 'error')
    } finally {
      setBusy(false)
    }
  }

  const acceptIncoming = async () => {
    if (busy) return
    setBusy(true)
    try {
      await profileApi.acceptFriend(user.id)
      setUser({ ...user, relationship: 'friend' })
      showToast(t('w.invites.accepted'), 'success')
    } catch {
      setNote(t('w.profile.79ff65'))
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="tg-add-contact">
      <MobileBackButton />
      <section className="tg-add-contact__card" aria-label={`@${user.username}`}>
        <Avatar label={user.display_name || user.username} initials={user.avatar_emoji || undefined} size={96} />
        <p className="tg-add-contact__name">{user.display_name || user.username}</p>
        <p className="tg-add-contact__hint">@{user.username}</p>
        {user.relationship === 'self' ? (
          <p className="tg-add-contact__hint">{t('w.invites.selfCard')}</p>
        ) : user.relationship === 'friend' ? (
          <Button variant="filled" loading={busy} onClick={() => void openChat()}>
            {t('w.profile.78345b')}
          </Button>
        ) : user.relationship === 'outgoing' ? (
          <p className="tg-add-contact__hint">{t('w.invites.outgoingPending')}</p>
        ) : user.relationship === 'incoming' ? (
          <>
            <p className="tg-add-contact__hint">{t('w.invites.incomingPrompt')}</p>
            <Button variant="filled" loading={busy} onClick={() => void acceptIncoming()}>
              {t('w.invites.acceptFriend')}
            </Button>
          </>
        ) : (
          <Button variant="filled" loading={busy} onClick={() => void sendFriend()}>
            {t('w.profile.8192c3')}
          </Button>
        )}
        {note ? (
          <p className="tg-add-contact__hint" role="status">
            {note}
          </p>
        ) : null}
      </section>
    </div>
  )
}
