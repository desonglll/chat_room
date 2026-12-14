import { useEffect, useRef, useState } from 'react'
import { authStore, searchChatMessages, selectToken } from '@tg/core'
import type { StoredMessage } from '@tg/core'
import { IconButton, Spinner } from '@tg/ui'
import { useStore } from 'zustand/react'
import { apiClient } from '../../app/client'
import { t } from '../../i18n/index'
import { jumpInChat } from './chatJumpBus'
import { inChatSearchStore } from './inChatSearchStore'

function ChevronSvg({ up }: { up?: boolean }) {
  return (
    <svg
      width="18"
      height="18"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      <path d={up ? 'M18 15l-6-6-6 6' : 'M6 9l6 6 6-6'} />
    </svg>
  )
}

function CloseSvg() {
  return (
    <svg
      width="18"
      height="18"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      strokeLinecap="round"
      aria-hidden="true"
    >
      <path d="M6 6l12 12M18 6 6 18" />
    </svg>
  )
}

export function InChatSearchBar({ chatId }: { chatId: string }) {
  const openChatId = useStore(inChatSearchStore, (state) => state.openChatId)
  const token = useStore(authStore, selectToken)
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
    inChatSearchStore.getState().setQuery('')
    setResults([])
    setIndex(0)
    setSearched(false)
    globalThis.setTimeout(() => inputRef.current?.focus(), 0)
  }, [open, chatId])

  useEffect(() => {
    if (!open || !token) return
    const trimmed = query.trim()
    inChatSearchStore.getState().setQuery(trimmed)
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
          if (items[0]) jumpInChat(chatId, items[0].id)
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
    }, 240)
    return () => {
      cancelled = true
      globalThis.clearTimeout(timer)
    }
  }, [open, token, chatId, query])

  if (!open) return null

  const step = (delta: number) => {
    if (results.length === 0) return
    const next = (index + delta + results.length) % results.length
    setIndex(next)
    const item = results[next]
    if (item) jumpInChat(chatId, item.id)
  }

  return (
    <div className="tg-inchat-search" role="search" aria-label={t('w.ux.searchInChat')}>
      <input
        ref={inputRef}
        type="search"
        className="tg-inchat-search__input"
        value={query}
        onChange={(e) => setQuery(e.target.value)}
        onKeyDown={(e) => {
          if (e.key === 'Escape') {
            e.preventDefault()
            inChatSearchStore.getState().close()
          } else if (e.key === 'Enter') {
            e.preventDefault()
            step(e.shiftKey ? -1 : 1)
          }
        }}
        placeholder={t('w.ux.searchPlaceholder')}
        aria-label={t('w.ux.searchInChat')}
      />
      {loading ? (
        <Spinner size="sm" label={t('w.ux.searchInChat')} />
      ) : searched ? (
        <span className="tg-inchat-search__count" aria-live="polite">
          {results.length === 0 ? t('w.ux.searchEmpty') : t('w.ux.searchCount', index + 1, results.length)}
        </span>
      ) : null}
      <IconButton
        label={t('w.ux.prevMatch')}
        variant="plain"
        size="sm"
        disabled={results.length < 2}
        onClick={() => step(1)}
      >
        <ChevronSvg up />
      </IconButton>
      <IconButton
        label={t('w.ux.nextMatch')}
        variant="plain"
        size="sm"
        disabled={results.length < 2}
        onClick={() => step(-1)}
      >
        <ChevronSvg />
      </IconButton>
      <IconButton
        label={t('w.ux.close')}
        variant="plain"
        size="sm"
        onClick={() => inChatSearchStore.getState().close()}
      >
        <CloseSvg />
      </IconButton>
    </div>
  )
}
