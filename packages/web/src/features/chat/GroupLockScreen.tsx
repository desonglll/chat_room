import { useState } from 'react'
import { authStore, chatListStore, messageStore, selectToken, setGroupLock, uiStore } from '@tg/core'
import type { Chat, ConversationSummary } from '@tg/core'
import { Button, IconButton, Modal } from '@tg/ui'
import { useStore } from 'zustand/react'
import { apiClient } from '../../app/client'
import { showToast } from '../../app/toast'
import { t } from '../../i18n/index'

export function LockIcon() {
  return (
    <svg
      width="20"
      height="20"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      aria-hidden="true"
    >
      <rect x="4" y="11" width="16" height="10" rx="2" />
      <path d="M8 11V7a4 4 0 0 1 8 0v4" />
    </svg>
  )
}

export function UnlockIcon() {
  return (
    <svg
      width="20"
      height="20"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      aria-hidden="true"
    >
      <rect x="4" y="11" width="16" height="10" rx="2" />
      <path d="M8 11V7a4 4 0 0 1 7.6-1.7" />
    </svg>
  )
}

export function GroupLockButton({ chatId, variant = 'icon' }: { chatId: string; variant?: 'icon' | 'button' }) {
  const token = useStore(authStore, selectToken)
  const viewerId = useStore(authStore, (state) => state.session?.user.id ?? '')
  const [confirmOpen, setConfirmOpen] = useState(false)
  const [busy, setBusy] = useState(false)

  const performLock = async () => {
    if (!token || busy) return
    setBusy(true)
    try {
      const result = await setGroupLock(apiClient, chatId, token, true)
      chatListStore
        .getState()
        .setChatLockState(chatId, true, result.lock_scope ?? 'group', result.locked_by ?? viewerId)
      messageStore.getState().clearChat(chatId)
      const panel = uiStore.getState().activePanel
      if (panel === 'chatInfo' || panel === 'aiAnalyst') uiStore.getState().closePanel()
      setConfirmOpen(false)
      showToast(t('w.lock.lockedToast'), 'success')
    } catch {
      showToast(t('w.lock.failed'), 'error')
    } finally {
      setBusy(false)
    }
  }

  return (
    <>
      {variant === 'icon' ? (
        <IconButton
          label={t('w.lock.btn')}
          variant="plain"
          className="tg-chat__lock-btn"
          onClick={() => setConfirmOpen(true)}
        >
          <LockIcon />
        </IconButton>
      ) : (
        <Button variant="danger" onClick={() => setConfirmOpen(true)} fullWidth>
          {t('w.lock.btn')}
        </Button>
      )}
      <Modal
        open={confirmOpen}
        onClose={() => !busy && setConfirmOpen(false)}
        title={t('w.lock.title')}
        footer={
          <>
            <Button variant="text" onClick={() => setConfirmOpen(false)} disabled={busy}>
              {t('w.lock.cancel')}
            </Button>
            <Button variant="danger" onClick={() => void performLock()} disabled={busy}>
              {busy ? t('w.lock.locking') : t('w.lock.confirm')}
            </Button>
          </>
        }
      >
        <p style={{ margin: 0, lineHeight: 1.5 }}>{t('w.lock.desc')}</p>
      </Modal>
    </>
  )
}

export function GroupLockScreen({
  chatId,
  chat,
  row,
}: {
  chatId: string
  chat: Chat | null
  row: ConversationSummary | undefined
}) {
  const token = useStore(authStore, selectToken)
  const [busy, setBusy] = useState(false)
  const role = chat?.membership_role ?? row?.group?.membership_role
  const lockScope = chat?.lock_scope ?? row?.lock_scope ?? row?.group?.lock_scope ?? 'group'
  const isSystemLock = lockScope === 'system'
  const canUnlock = !isSystemLock && role === 'owner'

  const performUnlock = async () => {
    if (!token || busy || !canUnlock) return
    setBusy(true)
    try {
      await setGroupLock(apiClient, chatId, token, false)
      chatListStore.getState().setChatLockState(chatId, false, null, null)
      showToast(t('w.lock.unlockedToast'), 'success')
    } catch {
      showToast(t('w.lock.failed'), 'error')
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="tg-chat__lock-screen" role="status">
      <div className="tg-chat__lock-card">
        <div className="tg-chat__lock-icon">
          <LockIcon />
        </div>
        <h3 className="tg-chat__lock-title">{t('w.lock.screenTitle')}</h3>
        <p className="tg-chat__lock-desc">
          {isSystemLock
            ? t('w.lock.screenSystemDesc')
            : canUnlock
              ? t('w.lock.screenOwnerDesc')
              : t('w.lock.screenMemberDesc')}
        </p>
        {canUnlock ? (
          <Button variant="filled" onClick={() => void performUnlock()} disabled={busy}>
            {busy ? t('w.lock.unlocking') : t('w.lock.unlockBtn')}
          </Button>
        ) : null}
      </div>
    </div>
  )
}
