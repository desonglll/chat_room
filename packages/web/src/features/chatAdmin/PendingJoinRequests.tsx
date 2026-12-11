import { useEffect, useState } from 'react'
import type { ChatMembership } from '@tg/core'
import { authStore, listChatMembers, selectToken, updateChatMember } from '@tg/core'
import { Avatar, Button } from '@tg/ui'
import { useStore } from 'zustand/react'
import { apiClient } from '../../app/client'
import { showToast } from '../../app/toast'
import { t } from '../../i18n/index'

export function PendingJoinRequests({ chatId, canReview }: { chatId: string; canReview: boolean }) {
  const token = useStore(authStore, selectToken)
  const [requests, setRequests] = useState<ChatMembership[]>([])
  const [busyId, setBusyId] = useState('')

  useEffect(() => {
    if (!token || !canReview) return
    let alive = true
    void listChatMembers(apiClient, chatId, token)
      .then((all) => {
        if (alive) setRequests(all.filter((m) => m.status === 'pending'))
      })
      .catch(() => {})
    return () => {
      alive = false
    }
  }, [chatId, token, canReview])

  if (!canReview || requests.length === 0) return null

  const decide = async (userId: string, action: 'approve' | 'reject') => {
    if (!token || busyId) return
    setBusyId(userId)
    try {
      await updateChatMember(apiClient, chatId, userId, token, action)
      setRequests((prev) => prev.filter((item) => item.user_id !== userId))
      showToast(action === 'approve' ? t('w.invites.approve') : t('w.invites.reject'), 'success')
    } catch {
      showToast(t('w.ux.actionFailed'), 'error')
    } finally {
      setBusyId('')
    }
  }

  return (
    <section aria-label={t('w.invites.pendingRequests')} style={{ padding: '8px 16px' }}>
      <h4 style={{ margin: '0 0 8px', fontSize: '13px', color: 'var(--tg-text-secondary)' }}>
        {t('w.invites.pendingRequests')} ({requests.length})
      </h4>
      <ul style={{ listStyle: 'none', margin: 0, padding: 0, display: 'flex', flexDirection: 'column', gap: '8px' }}>
        {requests.map((member) => (
          <li
            key={member.user_id}
            style={{ display: 'flex', alignItems: 'center', gap: '10px', justifyContent: 'space-between' }}
          >
            <div style={{ display: 'flex', alignItems: 'center', gap: '8px', minWidth: 0 }}>
              <Avatar
                label={member.nickname || member.username}
                initials={member.avatar_emoji || undefined}
                size="sm"
              />
              <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap', fontSize: '14px' }}>
                {member.nickname || member.username}
              </span>
            </div>
            <div style={{ display: 'flex', gap: '6px', flex: 'none' }}>
              <Button
                size="sm"
                variant="filled"
                loading={busyId === member.user_id}
                onClick={() => void decide(member.user_id, 'approve')}
              >
                {t('w.invites.approve')}
              </Button>
              <Button
                size="sm"
                variant="text"
                disabled={busyId === member.user_id}
                onClick={() => void decide(member.user_id, 'reject')}
              >
                {t('w.invites.reject')}
              </Button>
            </div>
          </li>
        ))}
      </ul>
    </section>
  )
}
