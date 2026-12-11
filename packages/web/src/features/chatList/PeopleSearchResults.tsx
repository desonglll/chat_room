import { useEffect, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import type { SocialUser } from '@tg/core'
import { ApiError, authStore, chatListStore, createSocialApi, selectToken } from '@tg/core'
import { Avatar, Button } from '@tg/ui'
import { useStore } from 'zustand/react'
import { apiClient } from '../../app/client'
import { showToast } from '../../app/toast'
import { t } from '../../i18n/index'
import { loadChatList } from './chatListController'

export function PeopleSearchResults({ query }: { query: string }) {
  const token = useStore(authStore, selectToken)
  const navigate = useNavigate()
  const [users, setUsers] = useState<SocialUser[]>([])
  const [busyId, setBusyId] = useState('')
  const trimmed = query.trim().replace(/^@+/, '')

  useEffect(() => {
    if (!token || [...trimmed].length < 2) {
      setUsers([])
      return
    }
    let alive = true
    const timer = globalThis.setTimeout(() => {
      const social = createSocialApi(apiClient, () => token)
      void social.search(trimmed).then(
        (found) => alive && setUsers(found),
        () => alive && setUsers([]),
      )
    }, 280)
    return () => {
      alive = false
      globalThis.clearTimeout(timer)
    }
  }, [token, trimmed])

  if (users.length === 0) return null
  const social = createSocialApi(apiClient, () => token || null)

  const handleMessage = async (user: SocialUser) => {
    if (busyId) return
    setBusyId(user.id)
    try {
      const roomId = await social.openPrivateChat(user.id)
      void loadChatList({ client: apiClient, token, store: chatListStore })
      void navigate(`/chat/${encodeURIComponent(roomId)}`)
    } catch {
      showToast(t('w.contacts.cannotOpen'), 'error')
    } finally {
      setBusyId('')
    }
  }

  const handleAdd = async (user: SocialUser) => {
    if (busyId) return
    setBusyId(user.id)
    try {
      await social.sendRequest(user.id)
      setUsers((prev) =>
        prev.map((u) =>
          u.id === user.id ? { ...u, relationship: u.relationship === 'incoming' ? 'friend' : 'outgoing' } : u,
        ),
      )
      showToast(t('w.invites.sentToast'), 'success')
    } catch (error) {
      showToast(
        error instanceof ApiError && error.status === 429 ? t('w.invites.rateLimited') : t('w.contacts.failed'),
        'error',
      )
    } finally {
      setBusyId('')
    }
  }

  return (
    <section aria-label={t('w.invites.peopleSection')} style={{ padding: '6px 8px' }}>
      <p style={{ margin: '4px 8px 6px', fontSize: '12px', fontWeight: 600, color: 'var(--tg-text-secondary)' }}>
        {t('w.invites.peopleSection')}
      </p>
      <ul style={{ listStyle: 'none', margin: 0, padding: 0, display: 'flex', flexDirection: 'column', gap: '4px' }}>
        {users.slice(0, 8).map((user) => {
          const label = user.remark || user.display_name || user.username
          return (
            <li
              key={user.id}
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: '10px',
                padding: '6px 8px',
                borderRadius: '10px',
              }}
            >
              <Avatar label={label} initials={user.avatar_emoji || undefined} size="sm" />
              <div style={{ flex: 1, minWidth: 0 }}>
                <div
                  style={{
                    fontSize: '14px',
                    fontWeight: 500,
                    overflow: 'hidden',
                    textOverflow: 'ellipsis',
                    whiteSpace: 'nowrap',
                  }}
                >
                  {label}
                </div>
                <div style={{ fontSize: '12px', color: 'var(--tg-text-secondary)' }}>@{user.username}</div>
              </div>
              {user.relationship === 'friend' ? (
                <Button size="sm" variant="tonal" loading={busyId === user.id} onClick={() => void handleMessage(user)}>
                  {t('w.ux.messageUser')}
                </Button>
              ) : user.relationship === 'outgoing' ? (
                <span style={{ fontSize: '12px', color: 'var(--tg-text-secondary)' }}>{t('w.contacts.waiting')}</span>
              ) : (
                <Button size="sm" variant="filled" loading={busyId === user.id} onClick={() => void handleAdd(user)}>
                  {user.relationship === 'incoming' ? t('w.contacts.accept') : t('w.ux.addFriend')}
                </Button>
              )}
            </li>
          )
        })}
      </ul>
    </section>
  )
}
