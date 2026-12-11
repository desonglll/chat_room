/**
 * «联系人» (`/contacts`, TG-702; Telegram layout TG-903): a filter field and tabs over the
 * friends list (presence, online first, click to chat, actions in the row menu), friend
 * requests, the blocklist, and finding people by username. Every rule is the server's.
 */
import { useCallback, useEffect, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import type { PendingGroupInvitation, SocialApi } from '@tg/core'
import {
  authStore,
  chatListStore,
  declineMyInvitation,
  listMyInvitations,
  requestChatJoin,
  selectToken,
} from '@tg/core'
import { Button, Modal } from '@tg/ui'
import { useStore } from 'zustand/react'
import { apiClient } from '../../app/client'
import { showToast } from '../../app/toast'
import { t } from '../../i18n/index'
import { loadChatList } from '../chatList/chatListController'
import { AddContact, BlockedList, RequestsList } from './ContactsTabs'
import { FriendsList } from './FriendsList'
import { socialApi } from './socialApi'
import { useContacts } from './useContacts'
import { useFriendStatuses } from './useFriendStatuses'
import { MobileBackButton } from '../shell/MobileBackButton'
// TG-1003: this screen is lazy, so its stylesheet travels with it, not in the first paint.
import './contacts.css'

type Tab = 'friends' | 'requests' | 'blocked' | 'add'

export function ContactsPage({ api = socialApi }: { api?: SocialApi }) {
  const token = useStore(authStore, selectToken)
  const contacts = useContacts(api)
  const { data, loaded, failed } = contacts
  const statuses = useFriendStatuses(api, data.friends.length)
  const [tab, setTab] = useState<Tab>('friends')
  const [filter, setFilter] = useState('')
  const [note, setNote] = useState('')
  const [invitations, setInvitations] = useState<PendingGroupInvitation[]>([])
  const [confirm, setConfirm] = useState<{ kind: 'remove' | 'block'; userId: string; name: string } | null>(null)
  const [confirmBusy, setConfirmBusy] = useState(false)
  const navigate = useNavigate()

  const loadInvites = useCallback(() => {
    if (!token) return
    void listMyInvitations(apiClient, token).then(setInvitations, () => {})
  }, [token])

  useEffect(() => {
    loadInvites()
  }, [loadInvites])

  const act = (change: () => Promise<unknown>, done: string) =>
    contacts.act(change).then((ok) => {
      const msg = ok ? done : t('w.contacts.failed')
      setNote(msg)
      showToast(msg, ok ? 'success' : 'error')
      return ok
    })

  const openChat = (userId: string) =>
    void api.openPrivateChat(userId).then(
      (chatId) => {
        if (token) void loadChatList({ client: apiClient, token, store: chatListStore })
        void navigate(`/chat/${encodeURIComponent(chatId)}`)
      },
      () => {
        setNote(t('w.contacts.cannotOpen'))
        showToast(t('w.contacts.cannotOpen'), 'error')
      },
    )

  const acceptInvite = async (roomId: string) => {
    if (!token) return
    try {
      await requestChatJoin(apiClient, roomId, token, '')
      setInvitations((prev) => prev.filter((item) => item.room_id !== roomId))
      await loadChatList({ client: apiClient, token, store: chatListStore })
      showToast(t('w.invites.accepted'), 'success')
      void navigate(`/chat/${encodeURIComponent(roomId)}`)
    } catch {
      showToast(t('w.ux.actionFailed'), 'error')
    }
  }

  const declineInvite = async (roomId: string) => {
    if (!token) return
    try {
      await declineMyInvitation(apiClient, token, roomId)
      setInvitations((prev) => prev.filter((item) => item.room_id !== roomId))
      showToast(t('w.invites.declined'), 'info')
    } catch {
      showToast(t('w.ux.actionFailed'), 'error')
    }
  }

  const pendingCount = data.incoming.length + invitations.length
  const tabs: { id: Tab; label: string }[] = [
    { id: 'friends', label: t('w.contacts.friends', data.friends.length) },
    { id: 'requests', label: t('w.contacts.requests', pendingCount) },
    { id: 'blocked', label: t('w.contacts.blocked') },
    { id: 'add', label: t('w.contacts.add') },
  ]

  const friendName = (userId: string) => {
    const f = data.friends.find((item) => item.id === userId)
    return f ? f.remark || f.display_name || f.username : ''
  }

  return (
    <section className="tg-contacts" aria-label={t('w.contacts.title')}>
      <header className="tg-contacts__header">
        <div className="tg-contacts__titlebar">
          <MobileBackButton />
          <h2>{t('w.contacts.title')}</h2>
        </div>
        {tab === 'friends' ? (
          <input
            className="tg-contacts__filter"
            type="search"
            aria-label={t('w.contacts.filter')}
            placeholder={t('w.contacts.filter')}
            value={filter}
            onChange={(event) => setFilter(event.target.value)}
          />
        ) : null}
        <div className="tg-contacts__tabs" role="tablist">
          {tabs.map((item) => (
            <button
              key={item.id}
              type="button"
              role="tab"
              aria-selected={tab === item.id}
              onClick={() => setTab(item.id)}
            >
              {item.label}
            </button>
          ))}
        </div>
      </header>
      {note ? (
        <p className="tg-contacts__note" role="status">
          {note}
        </p>
      ) : null}
      {loaded && failed ? <p role="alert">{t('w.contacts.loadFailed')}</p> : null}

      {tab === 'friends' ? (
        <FriendsList
          friends={data.friends}
          statuses={statuses}
          query={filter}
          loaded={loaded}
          actions={{
            open: openChat,
            saveRemark: (userId, remark) => act(() => api.setRemark(userId, remark), t('w.contacts.remarkSaved')),
            remove: (userId) => setConfirm({ kind: 'remove', userId, name: friendName(userId) }),
            block: (userId) => setConfirm({ kind: 'block', userId, name: friendName(userId) }),
          }}
        />
      ) : null}
      {tab === 'requests' ? (
        <RequestsList
          data={data}
          act={act}
          api={api}
          invitations={invitations}
          onAcceptInvite={acceptInvite}
          onDeclineInvite={declineInvite}
        />
      ) : null}
      {tab === 'blocked' ? <BlockedList data={data} act={act} api={api} /> : null}
      {tab === 'add' ? <AddContact act={act} api={api} openChat={openChat} /> : null}

      <Modal
        open={confirm !== null}
        onClose={() => !confirmBusy && setConfirm(null)}
        title={confirm?.kind === 'block' ? t('w.contacts.block') : t('w.contacts.remove')}
        size="sm"
        footer={
          <>
            <Button variant="text" onClick={() => setConfirm(null)} disabled={confirmBusy}>
              {t('w.ux.cancel')}
            </Button>
            <Button
              variant="danger"
              loading={confirmBusy}
              onClick={() => {
                if (!confirm) return
                setConfirmBusy(true)
                const run =
                  confirm.kind === 'block'
                    ? act(() => api.block(confirm.userId), t('w.contacts.blockedDone'))
                    : act(() => api.removeFriend(confirm.userId), t('w.contacts.removed'))
                void run.finally(() => {
                  setConfirmBusy(false)
                  setConfirm(null)
                })
              }}
            >
              {confirm?.kind === 'block' ? t('w.contacts.block') : t('w.contacts.remove')}
            </Button>
          </>
        }
      >
        <p style={{ margin: 0, lineHeight: 1.5 }}>
          {confirm?.kind === 'block'
            ? t('w.invites.confirmBlock', { name: confirm.name })
            : t('w.invites.confirmRemove', { name: confirm?.name ?? '' })}
        </p>
      </Modal>
    </section>
  )
}

export default ContactsPage
