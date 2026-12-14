import { useState, type ReactNode } from 'react'
import { copyText } from '../../../app/platform'
import { showToast } from '../../../app/toast'
import { t } from '../../../i18n/index'
import { linkify } from './linkify'

function SpoilerSpan({ children }: { children: ReactNode }) {
  const [revealed, setRevealed] = useState(false)
  return (
    <span
      role="button"
      tabIndex={0}
      className="tg-bubble__spoiler"
      aria-label={t('w.ux.spoilerHint')}
      aria-expanded={revealed}
      data-revealed={revealed ? '' : undefined}
      onClick={(e) => {
        e.stopPropagation()
        setRevealed((v) => !v)
      }}
      onKeyDown={(e) => {
        if (e.key === 'Enter' || e.key === ' ') {
          e.preventDefault()
          e.stopPropagation()
          setRevealed((v) => !v)
        }
      }}
    >
      {children}
    </span>
  )
}

function CodeBlock({ lang, code }: { lang: string; code: string }) {
  const [copied, setCopied] = useState(false)
  const trimmed = code.replace(/\n$/, '')
  return (
    <div className="tg-code-block" onClick={(e) => e.stopPropagation()}>
      <div className="tg-code-block__header">
        <span className="tg-code-block__lang">{lang || 'code'}</span>
        <button
          type="button"
          className="tg-code-block__copy"
          onClick={() => {
            void copyText(trimmed).then((ok) => {
              if (!ok) return showToast(t('w.ux.actionFailed'), 'error')
              setCopied(true)
              showToast(t('w.ux.copied'), 'success')
              globalThis.setTimeout(() => setCopied(false), 1800)
            })
          }}
        >
          {copied ? t('w.ux.codeCopied') : t('w.ux.copyCode')}
        </button>
      </div>
      <pre className="tg-bubble__pre tg-code-block__pre">
        <code>{code}</code>
      </pre>
    </div>
  )
}

function renderTextWithHighlight(text: string, highlight: string, keyPrefix: string): ReactNode {
  if (!highlight) return text
  const needle = highlight.toLowerCase()
  const lower = text.toLowerCase()
  if (!lower.includes(needle)) return text
  const out: ReactNode[] = []
  let pos = 0
  let idx = 0
  while (pos < text.length) {
    const found = lower.indexOf(needle, pos)
    if (found < 0) {
      out.push(text.slice(pos))
      break
    }
    if (found > pos) out.push(text.slice(pos, found))
    out.push(
      <mark key={`${keyPrefix}-m-${idx++}`} className="tg-search-mark">
        {text.slice(found, found + needle.length)}
      </mark>,
    )
    pos = found + needle.length
  }
  return out
}

function renderLinks(text: string, keyPrefix: string, highlight: string): ReactNode[] {
  return linkify(text).map((segment, idx) =>
    segment.type === 'link' ? (
      <a
        key={`${keyPrefix}-l-${idx}`}
        className="tg-bubble__link"
        href={segment.href}
        target="_blank"
        rel="noopener noreferrer"
        onClick={(event) => event.stopPropagation()}
      >
        {renderTextWithHighlight(segment.text, highlight, `${keyPrefix}-lt-${idx}`)}
      </a>
    ) : (
      <span key={`${keyPrefix}-t-${idx}`}>
        {renderTextWithHighlight(segment.text, highlight, `${keyPrefix}-tx-${idx}`)}
      </span>
    ),
  )
}

const INLINE_PATTERN =
  /(`[^`\n]+`|\[([^\]\n]+)\]\((https?:\/\/[^\s)]+|mailto:[^\s)]+)\)|\*\*([^*\n]+)\*\*|~~([^~\n]+)~~|\|\|([^|\n]+)\|\||<u>([^<\n]+)<\/u>|\*([^*\n]+)\*)/g

function renderInline(text: string, keyPrefix: string, highlight: string): ReactNode[] {
  const nodes: ReactNode[] = []
  let last = 0
  let part = 0
  for (const match of text.matchAll(INLINE_PATTERN)) {
    const start = match.index ?? 0
    if (start > last) nodes.push(...renderLinks(text.slice(last, start), `${keyPrefix}-${part++}`, highlight))
    const raw = match[0]
    if (raw.startsWith('`')) {
      const snippet = raw.slice(1, -1)
      nodes.push(
        <code
          key={`${keyPrefix}-c-${part++}`}
          className="tg-bubble__code"
          title={t('w.ux.copyCode')}
          onClick={(event) => {
            event.stopPropagation()
            void copyText(snippet).then((ok) => {
              if (ok) showToast(t('w.ux.copied'), 'success')
            })
          }}
        >
          {renderTextWithHighlight(snippet, highlight, `${keyPrefix}-cd-${part}`)}
        </code>,
      )
    } else if (match[2] !== undefined && match[3] !== undefined) {
      nodes.push(
        <a
          key={`${keyPrefix}-ml-${part++}`}
          className="tg-bubble__link"
          href={match[3]}
          target="_blank"
          rel="noopener noreferrer"
          onClick={(event) => event.stopPropagation()}
        >
          {renderTextWithHighlight(match[2], highlight, `${keyPrefix}-mlt-${part}`)}
        </a>,
      )
    } else if (match[4] !== undefined) {
      nodes.push(
        <strong key={`${keyPrefix}-b-${part++}`}>{renderLinks(match[4], `${keyPrefix}-bi-${part}`, highlight)}</strong>,
      )
    } else if (match[5] !== undefined) {
      nodes.push(
        <del key={`${keyPrefix}-s-${part++}`}>{renderLinks(match[5], `${keyPrefix}-si-${part}`, highlight)}</del>,
      )
    } else if (match[6] !== undefined) {
      nodes.push(
        <SpoilerSpan key={`${keyPrefix}-sp-${part++}`}>
          {renderLinks(match[6], `${keyPrefix}-spi-${part}`, highlight)}
        </SpoilerSpan>,
      )
    } else if (match[7] !== undefined) {
      nodes.push(<u key={`${keyPrefix}-u-${part++}`}>{renderLinks(match[7], `${keyPrefix}-ui-${part}`, highlight)}</u>)
    } else if (match[8] !== undefined) {
      nodes.push(
        <em key={`${keyPrefix}-i-${part++}`}>{renderLinks(match[8], `${keyPrefix}-ii-${part}`, highlight)}</em>,
      )
    }
    last = start + raw.length
  }
  if (last < text.length) nodes.push(...renderLinks(text.slice(last), `${keyPrefix}-${part++}`, highlight))
  return nodes
}

const CODE_BLOCK_PATTERN = /```([a-zA-Z0-9_+-]*)\n?([\s\S]*?)```/g

/** Render message text with safe Markdown (code blocks with copy, inline code, bold, italic, underline, strike, spoiler, links, search highlights). */
export function renderFormattedText(text: string, highlight = ''): ReactNode[] {
  const nodes: ReactNode[] = []
  let last = 0
  let block = 0
  for (const match of text.matchAll(CODE_BLOCK_PATTERN)) {
    const start = match.index ?? 0
    if (start > last) nodes.push(...renderInline(text.slice(last, start), `b${block++}`, highlight))
    nodes.push(<CodeBlock key={`pre-${block++}`} lang={match[1] ?? ''} code={match[2] ?? ''} />)
    last = start + match[0].length
  }
  if (last < text.length) nodes.push(...renderInline(text.slice(last), `b${block++}`, highlight))
  return nodes
}
