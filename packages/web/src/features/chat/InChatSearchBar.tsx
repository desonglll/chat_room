import { useEffect, useRef, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { authStore, searchChatMessages, selectToken } from '@tg/core'
import type { StoredMessage } from '@tg/core'
import { IconButton } from '@tg/ui'
import { useStore } from 'zustand/react'
import { apiClient } from '../../app/client'
import { t } from '../../i18n/index'
import { inChatSearchStore } from './inChatSearchStore'

export function InChatSearchBar({ chatId }: { chatId: string }) {
  const openChatId = useStore(inChatSearchStore, (state) => state.openChatId)
  const token = useStore(authStore, selectToken)
  const navigate = useNavigate()
  const [query, setQuery] = useState('')
  const [results, setResults] = useState<StoredMessage[]>([])
  const [index, setIndex] = useState(0)
  const [loading, setLoading] = useState(false)
  const [searched, setSearched] = useState(false)
  const inputRef = useRef<HTMLInputElement>(null)

  const open = openChatId === chatId

  useEffect(() => {
    if (!open) return
    setQuery('')
    setResults([])
    setIndex(0)
    setSearched(false)
    globalThis.setTimeout(() => inputRef.current?.focus(), 0)
  }, [open, chatId])

  useEffect(() => {
    if (!open || !token) return
    const trimmed = query.trim()
    if (!trimmed) {
      setResults([])
      setSearched(false)
      setIndex(0)
      return
    }
    let cancelled = false
    const timer = globalThis.setTimeout(() => {
      setLoading(true)
      void searchChatMessages(apiClient, chatId, trimmed, { token }, '', 50)
        .then((items) => {
          if (cancelled) return
          setResults(items)
          setIndex(0)
          setSearched(true)
          if (items[0]) {
            void navigate(`/chat/${encodeURIComponent(chatId)}?message=${encodeURIComponent(items[0].id)}`, {
              replace: true,
            })
          }
        })
        .catch(() => {
          if (!cancelled) {
            setResults([])
            setSearched(true)
          }
        })
        .finally(() => {
          if (!cancelled) setLoading(false)
        })
    }, 260)
    return () => {
      cancelled = true
      globalThis.clearTimeout(timer)
    }
  }, [open, token, chatId, query, navigate])

  if (!open) return null

  const step = (delta: number) => {
    if (results.length === 0) return
    const next = (index + delta + results.length) % results.length
    setIndex(next)
    const item = results[next]
    if (item) {
      void navigate(`/chat/${encodeURIComponent(chatId)}?message=${encodeURIComponent(item.id)}`, { replace: true })
    }
  }

  return (
    <div
      style={{
        display: 'flex',
        alignItems: 'center',
        gap: '8px',
        padding: '6px 12px',
        background: 'var(--tg-surface)',
        borderBottom: '1px solid var(--tg-divider)',
      }}
    >
      <input
        ref={inputRef}
        type="search"
        value={query}
        onChange={(e) => setQuery(e.target.value)}
        onKeyDown={(e) => {
          if (e.key === 'Escape') inChatSearchStore.getState().close()
          else if (e.key === 'Enter') step(e.shiftKey ? -1 : 1)
        }}
        placeholder={t('w.ux.searchPlaceholder')}
        aria-label={t('w.ux.searchInChat')}
        style={{
          flex: 1,
          minWidth: 0,
          border: '1px solid var(--tg-divider)',
          borderRadius: '8px',
          padding: '6px 10px',
          background: 'var(--tg-surface-muted, var(--tg-surface-hover))',
          color: 'inherit',
          font: 'inherit',
        }}
      />
      {loading ? (
        <span style={{ fontSize: '12px', color: 'var(--tg-text-secondary)' }}>…</span>
      ) : searched ? (
        <span style={{ fontSize: '12px', color: 'var(--tg-text-secondary)', whiteSpace: 'nowrap' }}>
          {results.length === 0
            ? t('w.ux.searchEmpty')
            : t('w.ux.searchCount', { current: index + 1, total: results.length })}
        </span>
      ) : null}
      <IconButton label="Previous" variant="plain" size="sm" disabled={results.length < 2} onClick={() => step(1)}>
        ↑
      </IconButton>
      <IconButton label="Next" variant="plain" size="sm" disabled={results.length < 2} onClick={() => step(-1)}>
        ↓
      </IconButton>
      <IconButton
        label={t('w.ux.close')}
        variant="plain"
        size="sm"
        onClick={() => inChatSearchStore.getState().close()}
      >
        ✕
      </IconButton>
    </div>
  )
}
