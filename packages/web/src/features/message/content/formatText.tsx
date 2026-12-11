import { useState, type ReactNode } from 'react'
import { linkify } from './linkify'

function SpoilerSpan({ children }: { children: ReactNode }) {
  const [revealed, setRevealed] = useState(false)
  return (
    <span
      role="button"
      tabIndex={0}
      className="tg-bubble__spoiler"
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

function renderLinks(text: string, keyPrefix: string): ReactNode[] {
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
        {segment.text}
      </a>
    ) : (
      <span key={`${keyPrefix}-t-${idx}`}>{segment.text}</span>
    ),
  )
}

const INLINE_PATTERN =
  /(`[^`\n]+`|\[([^\]\n]+)\]\((https?:\/\/[^\s)]+|mailto:[^\s)]+)\)|\*\*([^*\n]+)\*\*|~~([^~\n]+)~~|\|\|([^|\n]+)\|\||<u>([^<\n]+)<\/u>|\*([^*\n]+)\*)/g

function renderInline(text: string, keyPrefix: string): ReactNode[] {
  const nodes: ReactNode[] = []
  let last = 0
  let part = 0
  for (const match of text.matchAll(INLINE_PATTERN)) {
    const start = match.index ?? 0
    if (start > last) nodes.push(...renderLinks(text.slice(last, start), `${keyPrefix}-${part++}`))
    const raw = match[0]
    if (raw.startsWith('`')) {
      nodes.push(
        <code key={`${keyPrefix}-c-${part++}`} className="tg-bubble__code">
          {raw.slice(1, -1)}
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
          {match[2]}
        </a>,
      )
    } else if (match[4] !== undefined) {
      nodes.push(<strong key={`${keyPrefix}-b-${part++}`}>{renderLinks(match[4], `${keyPrefix}-bi-${part}`)}</strong>)
    } else if (match[5] !== undefined) {
      nodes.push(<del key={`${keyPrefix}-s-${part++}`}>{renderLinks(match[5], `${keyPrefix}-si-${part}`)}</del>)
    } else if (match[6] !== undefined) {
      nodes.push(<SpoilerSpan key={`${keyPrefix}-sp-${part++}`}>{match[6]}</SpoilerSpan>)
    } else if (match[7] !== undefined) {
      nodes.push(<u key={`${keyPrefix}-u-${part++}`}>{renderLinks(match[7], `${keyPrefix}-ui-${part}`)}</u>)
    } else if (match[8] !== undefined) {
      nodes.push(<em key={`${keyPrefix}-i-${part++}`}>{renderLinks(match[8], `${keyPrefix}-ii-${part}`)}</em>)
    }
    last = start + raw.length
  }
  if (last < text.length) nodes.push(...renderLinks(text.slice(last), `${keyPrefix}-${part++}`))
  return nodes
}

const CODE_BLOCK_PATTERN = /```(?:[a-zA-Z0-9_-]*\n)?([\s\S]*?)```/g

/** Render message text with safe Markdown (code blocks, inline code, bold, italic, underline, strike, spoiler, links). */
export function renderFormattedText(text: string): ReactNode[] {
  const nodes: ReactNode[] = []
  let last = 0
  let block = 0
  for (const match of text.matchAll(CODE_BLOCK_PATTERN)) {
    const start = match.index ?? 0
    if (start > last) nodes.push(...renderInline(text.slice(last, start), `b${block++}`))
    nodes.push(
      <pre key={`pre-${block++}`} className="tg-bubble__pre">
        <code>{match[1]}</code>
      </pre>,
    )
    last = start + match[0].length
  }
  if (last < text.length) nodes.push(...renderInline(text.slice(last), `b${block++}`))
  return nodes
}
