/**
 * Per-message detailed read-receipt sheet: shows exact read_by (with read_at timestamps)
 * and unread_by members for both group chats and 1:1 DMs, updating live on WS read_receipt.
 */
import { useEffect, useMemo, useState } from 'react'
import {
  authStore,
  getMessageReadReceipts,
  messageStore,
  selectTimeline,
  selectToken,
  type MessageReadDetails,
  type MessageReaderEntry,
} from '@tg/core'
import { Avatar, Modal, Spinner } from '@tg/ui'
import { useStore } from 'zustand/react'
import { apiClient } from '../../app/client'
import './readReceiptsSheet.css'

const timeFmt = new Intl.DateTimeFormat('zh-CN', { hour: '2-digit', minute: '2-digit', hour12: false })
const dateTimeFmt = new Intl.DateTimeFormat('zh-CN', {
  month: 'numeric',
  day: 'numeric',
  hour: '2-digit',
  minute: '2-digit',
  hour12: false,
})

function formatReadTime(iso?: string): string {
  if (!iso) return ''
  const d = new Date(iso)
  if (Number.isNaN(d.getTime())) return ''
  const now = new Date()
  const sameDay =
    d.getFullYear() === now.getFullYear() && d.getMonth() === now.getMonth() && d.getDate() === now.getDate()
  return sameDay ? `今天 ${timeFmt.format(d)}` : dateTimeFmt.format(d)
}

function ReaderRow({ entry, showReadAt }: { entry: MessageReaderEntry; showReadAt: boolean }) {
  const name = entry.display_name?.trim() || entry.username
  return (
    <li className="tg-reads__row">
      <Avatar label={name} initials={entry.avatar_emoji || undefined} size={36} />
      <div className="tg-reads__info">
        <span className="tg-reads__name">{name}</span>
        {entry.display_name && entry.display_name !== entry.username ? (
          <span className="tg-reads__handle">@{entry.username}</span>
        ) : null}
      </div>
      {showReadAt && entry.read_at ? (
        <span className="tg-reads__time">{formatReadTime(entry.read_at)}</span>
      ) : null}
    </li>
  )
}

export function ReadReceiptsSheet({
  chatId,
  messageId,
  onClose,
}: {
  chatId: string
  messageId: string | null
  onClose: () => void
}) {
  const token = useStore(authStore, selectToken)
  const timeline = useStore(messageStore, selectTimeline(chatId))
  const [details, setDetails] = useState<MessageReadDetails | null>(null)
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState('')

  useEffect(() => {
    if (!messageId || !token) {
      setDetails(null)
      return
    }
    let cancelled = false
    setLoading(true)
    setError('')
    getMessageReadReceipts(apiClient, chatId, messageId, token)
      .then((res) => {
        if (!cancelled) setDetails(res)
      })
      .catch(() => {
        if (!cancelled) setError('无法加载已读详情，请稍后重试')
      })
      .finally(() => {
        if (!cancelled) setLoading(false)
      })
    return () => {
      cancelled = true
    }
  }, [chatId, messageId, token])

  // Merge live WS read_receipt updates while the sheet stays open.
  const merged = useMemo(() => {
    if (!details || !messageId) return details
    const targetMsg = timeline.messages.find((m) => m.type === 'broadcast' && m.message_id === messageId)
    if (!targetMsg || targetMsg.type !== 'broadcast') return details
    const targetMs = Date.parse(targetMsg.timestamp)
    const msgById = new Map<string, { ts: number; id: string }>()
    for (const m of timeline.messages) {
      if (m.type === 'broadcast') msgById.set(m.message_id, { ts: Date.parse(m.timestamp), id: m.message_id })
    }
    const readBy = [...details.read_by]
    const unreadBy: MessageReaderEntry[] = []
    for (const entry of details.unread_by) {
      const cursorMsgId = timeline.readCursors[entry.user_id]
      const cursor = cursorMsgId ? msgById.get(cursorMsgId) : undefined
      const nowRead =
        cursor !== undefined && (cursor.ts > targetMs || (cursor.ts === targetMs && cursor.id >= messageId))
      if (nowRead) {
        readBy.unshift({
          ...entry,
          read_at: timeline.readTimestamps?.[entry.user_id] ?? new Date().toISOString(),
        })
      } else {
        unreadBy.push(entry)
      }
    }
    return {
      ...details,
      read_count: readBy.length,
      total_recipients: readBy.length + unreadBy.length,
      read_by: readBy,
      unread_by: unreadBy,
    }
  }, [details, messageId, timeline.messages, timeline.readCursors, timeline.readTimestamps])

  return (
    <Modal open={messageId !== null} onClose={onClose} title="消息已读详情" size="sm">
      <div className="tg-reads">
        {loading && !merged ? (
          <div className="tg-reads__state">
            <Spinner label="正在加载已读详情…" />
          </div>
        ) : error ? (
          <p className="tg-reads__error">{error}</p>
        ) : merged ? (
          <>
            <div className="tg-reads__summary">
              <span className="tg-reads__pill tg-reads__pill--read">已读 {merged.read_count}</span>
              <span className="tg-reads__pill tg-reads__pill--unread">未读 {merged.unread_by.length}</span>
              <span className="tg-reads__total">共 {merged.total_recipients} 位成员</span>
            </div>

            <section className="tg-reads__section">
              <h4 className="tg-reads__heading">已读（{merged.read_by.length}）</h4>
              {merged.read_by.length === 0 ? (
                <p className="tg-reads__empty">暂无人已读</p>
              ) : (
                <ul className="tg-reads__list">
                  {merged.read_by.map((entry) => (
                    <ReaderRow key={entry.user_id} entry={entry} showReadAt />
                  ))}
                </ul>
              )}
            </section>

            <section className="tg-reads__section">
              <h4 className="tg-reads__heading">未读（{merged.unread_by.length}）</h4>
              {merged.unread_by.length === 0 ? (
                <p className="tg-reads__empty">所有成员均已读</p>
              ) : (
                <ul className="tg-reads__list">
                  {merged.unread_by.map((entry) => (
                    <ReaderRow key={entry.user_id} entry={entry} showReadAt={false} />
                  ))}
                </ul>
              )}
            </section>
          </>
        ) : null}
      </div>
    </Modal>
  )
}
