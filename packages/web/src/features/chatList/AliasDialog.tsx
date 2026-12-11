import { useEffect, useState } from 'react'
import { chatListStore, setConversationAlias } from '@tg/core'
import { Button, Modal, TextField } from '@tg/ui'
import { apiClient } from '../../app/client'
import { showToast } from '../../app/toast'
import { t } from '../../i18n/index'
import { loadChatList } from './chatListController'

export function AliasDialog({
  target,
  token,
  onClose,
}: {
  target: { roomId: string; alias: string } | null
  token: string
  onClose: () => void
}) {
  const [alias, setAlias] = useState('')
  const [saving, setSaving] = useState(false)

  useEffect(() => {
    if (target) setAlias(target.alias)
  }, [target])

  const save = async () => {
    if (!target || !token || saving) return
    setSaving(true)
    try {
      await setConversationAlias(apiClient, target.roomId, token, alias.trim())
      await loadChatList({ client: apiClient, token, store: chatListStore })
      onClose()
      showToast(t('w.ux.aliasSaved'), 'success')
    } catch {
      showToast(t('w.ux.actionFailed'), 'error')
    } finally {
      setSaving(false)
    }
  }

  return (
    <Modal
      open={target !== null}
      onClose={() => !saving && onClose()}
      title={t('w.ux.editAlias')}
      size="sm"
      footer={
        <>
          <Button variant="text" onClick={onClose} disabled={saving}>
            {t('w.ux.cancel')}
          </Button>
          <Button variant="filled" loading={saving} onClick={() => void save()}>
            {t('w.ux.save')}
          </Button>
        </>
      }
    >
      <TextField
        label={t('w.ux.aliasLabel')}
        value={alias}
        maxLength={64}
        fullWidth
        autoFocus
        onChange={(e) => setAlias(e.target.value)}
      />
    </Modal>
  )
}
