import { useEffect, useState } from 'react'
import { authStore, selectToken } from '@tg/core'
import { browserFetch } from '../../app/platform'
import './livePresence.css'

export interface RoomPresenceMember {
  user_id: string
  username: string
  display_name: string
  avatar_emoji: string
  state: 'in_room' | 'online_elsewhere' | 'offline'
  connected_at: string | null
  last_active_at: string | null
  typing_action: string | null
  typing_content: string | null
}

export interface RoomPresenceSnapshot {
  room_id: string
  generated_at: string
  online_in_room_count: number
  online_total_count: number
  total_members_count: number
  members: RoomPresenceMember[]
}

function formatClock(iso: string | null): string {
  if (!iso) return '未知'
  const date = new Date(iso)
  if (Number.isNaN(date.getTime())) return '未知'
  const diffSec = Math.floor((Date.now() - date.getTime()) / 1000)
  const hhmmss = date.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', second: '2-digit' })
  if (diffSec < 15) return `刚刚 (${hhmmss})`
  if (diffSec < 3600) return `${Math.floor(diffSec / 60)} 分钟前 (${hhmmss})`
  if (diffSec < 86400) return hhmmss
  return `${date.toLocaleDateString()} ${hhmmss}`
}

export function RoomPresenceSheet({ chatId, onClose }: { chatId: string; onClose(): void }) {
  const [data, setData] = useState<RoomPresenceSnapshot | null>(null)
  const [error, setError] = useState('')

  useEffect(() => {
    let active = true
    const load = async () => {
      try {
        const token = selectToken(authStore.getState())
        const resp = await browserFetch(`/api/chats/${encodeURIComponent(chatId)}/presence`, {
          headers: token ? { Authorization: `Bearer ${token}` } : {},
        })
        if (!resp.ok) throw new Error(`HTTP ${resp.status}`)
        const json = (await resp.json()) as RoomPresenceSnapshot
        if (active) {
          setData(json)
          setError('')
        }
      } catch (err) {
        if (active) setError((err as Error).message)
      }
    }
    void load()
    const timer = window.setInterval(() => void load(), 4000)
    return () => {
      active = false
      window.clearInterval(timer)
    }
  }, [chatId])

  const inRoom = data?.members.filter((m) => m.state === 'in_room') ?? []
  const elsewhere = data?.members.filter((m) => m.state === 'online_elsewhere') ?? []
  const offline = data?.members.filter((m) => m.state === 'offline') ?? []

  const renderMember = (m: RoomPresenceMember) => (
    <div key={m.user_id} className="tg-presence-sheet__row">
      <span className={`tg-presence-dot tg-presence-dot--${m.state}`} />
      <div style={{ flex: 1, minWidth: 0 }}>
        <div style={{ fontWeight: 600, fontSize: 13.5 }}>
          {m.avatar_emoji ? `${m.avatar_emoji} ` : ''}
          {m.display_name || m.username}{' '}
          <span style={{ fontWeight: 400, fontSize: 12, color: 'var(--tg-text-secondary)' }}>@{m.username}</span>
        </div>
        <div className="tg-presence-sheet__meta">
          {m.connected_at ? `上线时间：${formatClock(m.connected_at)} · ` : ''}
          最近活跃：{formatClock(m.last_active_at)}
        </div>
        {m.typing_content && (
          <div className="tg-presence-sheet__typing">正在输入：{m.typing_content}</div>
        )}
      </div>
    </div>
  )

  return (
    <div className="tg-presence-sheet__backdrop" onClick={onClose} role="dialog" aria-modal="true" aria-label="聊天室实时在线状态">
      <div className="tg-presence-sheet" onClick={(e) => e.stopPropagation()}>
        <div className="tg-presence-sheet__head">
          <strong>
            实时在线成员{' '}
            {data ? `(${data.online_in_room_count} 在室 / ${data.online_total_count} 在线 / 共 ${data.total_members_count} 人)` : ''}
          </strong>
          <button type="button" className="tg-ai-btn tg-ai-btn--ghost" onClick={onClose}>
            关闭
          </button>
        </div>
        <div className="tg-presence-sheet__body">
          {error && <div style={{ color: 'var(--tg-danger, currentColor)', fontSize: 13 }}>{error}</div>}
          {!data && !error && <div style={{ fontSize: 13, color: 'var(--tg-text-secondary)' }}>加载实时状态中…</div>}
          {inRoom.length > 0 && (
            <div>
              <div className="tg-presence-sheet__section">当前在聊天室内 ({inRoom.length})</div>
              {inRoom.map(renderMember)}
            </div>
          )}
          {elsewhere.length > 0 && (
            <div>
              <div className="tg-presence-sheet__section">在线 · 其他页面 ({elsewhere.length})</div>
              {elsewhere.map(renderMember)}
            </div>
          )}
          {offline.length > 0 && (
            <div>
              <div className="tg-presence-sheet__section">离线 ({offline.length})</div>
              {offline.map(renderMember)}
            </div>
          )}
        </div>
      </div>
    </div>
  )
}
