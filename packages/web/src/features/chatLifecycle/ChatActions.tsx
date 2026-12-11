/**
 * TG-701: the bottom of a group or channel's info panel — edit its profile, invite someone by
 * username, leave it, or (owner) delete it. Destructive actions confirm first.
 */
import { useEffect, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import type { Chat, SocialUser } from '@tg/core'
import { ApiError, authStore, createSocialApi, selectToken, setChatNickname } from '@tg/core'
import { Avatar, Button, Modal, TextField } from '@tg/ui'
import { apiClient } from '../../app/client'
import { showToast } from '../../app/toast'
import { t } from '../../i18n/index'
import { lifecycleActions, profileError } from './lifecycleModel'
import { invite, leave, remove, saveProfile } from './lifecycleApi'

type Dialog = 'edit' | 'invite' | 'nickname' | 'leave' | 'delete' | null

export function ChatActions({ chat }: { chat: Chat }) {
  const actions = lifecycleActions(chat.membership_role, chat.chat_type === 'private')
  const [dialog, setDialog] = useState<Dialog>(null)
  const [title, setTitle] = useState(chat.title)
  const [description, setDescription] = useState(chat.description)
  const [emoji, setEmoji] = useState(chat.avatar_emoji)
  const [username, setUsername] = useState('')
  const [directAdd, setDirectAdd] = useState(true)
  const [friends, setFriends] = useState<SocialUser[]>([])
  const [nickname, setNickname] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')
  const navigate = useNavigate()

  useEffect(() => {
    if (dialog === 'edit') {
      setTitle(chat.title)
      setDescription(chat.description)
      setEmoji(chat.avatar_emoji)
    } else if (dialog === 'invite') {
      const social = createSocialApi(apiClient, () => selectToken(authStore.getState()) || null)
      void social.friends().then(setFriends, () => {})
    }
  }, [dialog, chat.title, chat.description, chat.avatar_emoji])

  if (!actions.edit && !actions.invite && !actions.leave && !actions.delete && chat.chat_type === 'private') return null

  const run = async (work: () => Promise<unknown>, done: () => void) => {
    setBusy(true)
    setError('')
    try {
      await work()
      done()
    } catch {
      setError(t('w.lifecycle.failed'))
    } finally {
      setBusy(false)
    }
  }
  const close = () => {
    setDialog(null)
    setError('')
  }
  const profileProblem = profileError(title, description)
  const channel = chat.chat_type === 'channel'

  const submitInvite = async (targetUsername: string) => {
    const clean = targetUsername.trim().replace(/^@+/, '')
    if (!clean || busy) return
    setBusy(true)
    setError('')
    try {
      const result = await invite(chat.id, clean, directAdd)
      const msg =
        result.status === 'active'
          ? t('w.invites.addedToast', { name: result.username })
          : t('w.invites.invitedToast', { name: result.username })
      setNotice(msg)
      showToast(msg, 'success')
      setUsername('')
      close()
    } catch (failure) {
      if (failure instanceof ApiError && failure.status === 403) {
        setError(t('w.invites.privacyDenied'))
      } else if (failure instanceof ApiError && failure.status === 404) {
        setError(t('w.invites.notFound'))
      } else {
        setError(t('w.lifecycle.failed'))
      }
    } finally {
      setBusy(false)
    }
  }

  const filteredFriends = friends.filter((f) => {
    const q = username.trim().replace(/^@+/, '').toLowerCase()
    if (!q) return true
    return (
      f.username.toLowerCase().includes(q) ||
      f.display_name.toLowerCase().includes(q) ||
      f.remark.toLowerCase().includes(q)
    )
  })

  return (
    <section className="tg-lifecycle" aria-label={t('w.lifecycle.section')}>
      {actions.edit ? (
        <Button variant="text" fullWidth onClick={() => setDialog('edit')}>
          {t('w.lifecycle.edit')}
        </Button>
      ) : null}
      {actions.invite ? (
        <Button variant="text" fullWidth onClick={() => setDialog('invite')}>
          {t('w.lifecycle.invite')}
        </Button>
      ) : null}
      {chat.chat_type !== 'private' && chat.chat_type !== 'channel' ? (
        <Button variant="text" fullWidth onClick={() => setDialog('nickname')}>
          {t('w.ux.groupNickname')}
        </Button>
      ) : null}
      {actions.leave ? (
        <Button variant="danger" fullWidth onClick={() => setDialog('leave')}>
          {channel ? t('w.lifecycle.leaveChannel') : t('w.lifecycle.leaveGroup')}
        </Button>
      ) : null}
      {actions.delete ? (
        <Button variant="danger" fullWidth onClick={() => setDialog('delete')}>
          {channel ? t('w.lifecycle.deleteChannel') : t('w.lifecycle.deleteGroup')}
        </Button>
      ) : null}
      {notice ? <p role="status">{notice}</p> : null}

      <Modal open={dialog === 'edit'} onClose={close} title={t('w.lifecycle.edit')}>
        <form
          className="tg-lifecycle__form"
          onSubmit={(event) => {
            event.preventDefault()
            if (!profileProblem)
              void run(() => saveProfile(chat.id, { title: title.trim(), description, avatar_emoji: emoji }), close)
          }}
        >
          <TextField
            label={t('w.lifecycle.emoji')}
            value={emoji}
            maxLength={8}
            onChange={(e) => setEmoji(e.target.value)}
          />
          <TextField
            label={t('w.lifecycle.title')}
            value={title}
            maxLength={80}
            onChange={(e) => setTitle(e.target.value)}
            error={profileProblem && title ? t(profileProblem) : undefined}
          />
          <TextField
            label={t('w.lifecycle.description')}
            multiline
            rows={3}
            maxLength={300}
            value={description}
            onChange={(e) => setDescription(e.target.value)}
          />
          {error ? <p role="alert">{error}</p> : null}
          <Button type="submit" disabled={Boolean(profileProblem)} loading={busy}>
            {t('w.lifecycle.save')}
          </Button>
        </form>
      </Modal>

      <Modal open={dialog === 'invite'} onClose={close} title={t('w.lifecycle.invite')}>
        <form
          className="tg-lifecycle__form"
          onSubmit={(event) => {
            event.preventDefault()
            void submitInvite(username)
          }}
        >
          <TextField
            label={t('w.lifecycle.username')}
            value={username}
            hint={t('w.invites.pickFriends')}
            onChange={(e) => setUsername(e.target.value)}
          />
          <label style={{ display: 'flex', alignItems: 'center', gap: '8px', fontSize: '13px', cursor: 'pointer' }}>
            <input type="checkbox" checked={directAdd} onChange={(e) => setDirectAdd(e.target.checked)} />
            <span>{t('w.invites.directAdd')}</span>
          </label>
          {filteredFriends.length > 0 ? (
            <div
              style={{ maxHeight: '180px', overflowY: 'auto', display: 'flex', flexDirection: 'column', gap: '4px' }}
            >
              {filteredFriends.slice(0, 20).map((f) => (
                <button
                  key={f.id}
                  type="button"
                  disabled={busy}
                  onClick={() => void submitInvite(f.username)}
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '10px',
                    padding: '6px 8px',
                    borderRadius: '8px',
                    border: '1px solid var(--tg-divider)',
                    background: 'transparent',
                    color: 'inherit',
                    cursor: 'pointer',
                    textAlign: 'start',
                  }}
                >
                  <Avatar
                    label={f.remark || f.display_name || f.username}
                    initials={f.avatar_emoji || undefined}
                    size="sm"
                  />
                  <span
                    style={{ flex: 1, minWidth: 0, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}
                  >
                    {f.remark || f.display_name || f.username} <small style={{ opacity: 0.7 }}>@{f.username}</small>
                  </span>
                </button>
              ))}
            </div>
          ) : null}
          {error ? <p role="alert">{error}</p> : null}
          <Button type="submit" disabled={!username.trim()} loading={busy}>
            {t('w.lifecycle.sendInvite')}
          </Button>
        </form>
      </Modal>

      <Modal open={dialog === 'nickname'} onClose={close} title={t('w.ux.groupNickname')}>
        <form
          className="tg-lifecycle__form"
          onSubmit={(event) => {
            event.preventDefault()
            const token = selectToken(authStore.getState())
            if (!token) return
            void run(
              () => setChatNickname(apiClient, chat.id, token, nickname.trim()),
              () => {
                showToast(t('w.ux.groupNicknameSaved'), 'success')
                close()
              },
            )
          }}
        >
          <TextField
            label={t('w.ux.groupNickname')}
            hint={t('w.ux.groupNicknamePlaceholder')}
            value={nickname}
            maxLength={32}
            onChange={(e) => setNickname(e.target.value)}
          />
          {error ? <p role="alert">{error}</p> : null}
          <Button type="submit" loading={busy}>
            {t('w.ux.save')}
          </Button>
        </form>
      </Modal>

      <Modal
        open={dialog === 'leave' || dialog === 'delete'}
        onClose={close}
        title={
          dialog === 'delete' ? t('w.lifecycle.confirmDelete', chat.title) : t('w.lifecycle.confirmLeave', chat.title)
        }
      >
        <p>{dialog === 'delete' ? t('w.lifecycle.deleteWarning') : t('w.lifecycle.leaveWarning')}</p>
        {error ? <p role="alert">{error}</p> : null}
        <div className="tg-lifecycle__row">
          <Button variant="text" onClick={close}>
            {t('w.lifecycle.cancel')}
          </Button>
          <Button
            variant="danger"
            loading={busy}
            onClick={() =>
              void run(
                () => (dialog === 'delete' ? remove(chat.id) : leave(chat.id)),
                () => {
                  close()
                  void navigate('/')
                },
              )
            }
          >
            {dialog === 'delete' ? t('w.lifecycle.delete') : t('w.lifecycle.leave')}
          </Button>
        </div>
      </Modal>
    </section>
  )
}
