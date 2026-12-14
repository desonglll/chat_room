/**
 * Timestamp, edited marker and delivery ticks — rendered twice by design:
 *
 *  - `MessageMeta` is the visible one, absolutely positioned at the bubble's bottom-right;
 *  - `MetaSpacer` is an invisible clone the content puts inline after its last character.
 *
 * Because the spacer is the same markup in the same font, it is exactly as wide as the
 * visible meta, so the text reflows around it: when the last line has room the time sits
 * beside it, when it does not the spacer wraps and the bubble grows a line. The two can
 * never overlap at any text length. This is Telegram's trick; `metaParts` is the single
 * source both render from, which is what the no-overlap test pins.
 */
import type { BroadcastMessage } from '@tg/core'
import type { DeliveryStatus } from './types'
import { ClockGlyph, FailedGlyph, TickGlyph } from './icons'
import { ChannelPostMeta } from '../channel/ChannelPostMeta'
import type { ChannelPostParts } from '../channel/channelModel'
import { channelPostLabel, channelPostOf } from '../channel/channelModel'
import { t } from '../../i18n/index'

const timeFormat = new Intl.DateTimeFormat('zh-CN', { hour: '2-digit', minute: '2-digit', hour12: false })

export function formatMessageTime(timestamp: string): string {
  const parsed = new Date(timestamp)
  return Number.isNaN(parsed.getTime()) ? '' : timeFormat.format(parsed)
}

export function resolveDelivery(message: BroadcastMessage, explicit: DeliveryStatus | undefined): DeliveryStatus {
  if (explicit !== undefined) return explicit
  return message.delivery_state ?? 'sent'
}

const DELIVERY_LABEL: Record<DeliveryStatus, string> = {
  get sending() {
    return t('w.message.d948e6')
  },
  get sent() {
    return t('w.message.afb629')
  },
  get read() {
    return t('w.message.642ec8')
  },
  get failed() {
    return t('w.message.e767d3')
  },
}

export interface MetaParts {
  edited: boolean
  time: string
  /** `null` for incoming messages: ticks are only ever shown on your own messages. */
  delivery: DeliveryStatus | null
  /** Compact group read count label (e.g. `2/5`) for outgoing messages. */
  readBadge: string
  /** The whole meta as one sentence for assistive technology. */
  label: string
  /** TG-202: a channel post's views and signature, drawn before the time. */
  post: ChannelPostParts | null
}

export function metaParts(
  message: BroadcastMessage,
  outgoing: boolean,
  delivery: DeliveryStatus,
  readSummary?: { readCount: number; totalRecipients: number },
): MetaParts {
  const edited = message.edited_at !== null && message.recalled_at === null
  const time = formatMessageTime(message.timestamp)
  const shown = outgoing ? delivery : null
  const post = channelPostOf(message)
  const readBadge =
    outgoing &&
    (shown === 'sent' || shown === 'read') &&
    readSummary &&
    readSummary.totalRecipients > 1
      ? `${readSummary.readCount}/${readSummary.totalRecipients}`
      : ''
  const label = [
    post ? channelPostLabel(post) : '',
    edited ? t('w.message.c36776') : '',
    time,
    readBadge ? `${readBadge} 已读` : '',
    shown === null ? '' : DELIVERY_LABEL[shown],
  ]
    .filter(Boolean)
    .join(' ')
  return { edited, time, delivery: shown, readBadge, label, post }
}

function DeliveryIcon({ delivery }: { delivery: DeliveryStatus }) {
  if (delivery === 'sending') return <ClockGlyph />
  if (delivery === 'failed') return <FailedGlyph />
  return <TickGlyph double={delivery === 'read'} />
}

function MetaInner({
  parts,
  visible = false,
  onRetry,
  onViewReadReceipts,
}: {
  parts: MetaParts
  visible?: boolean
  onRetry?: (() => void) | undefined
  onViewReadReceipts?: (() => void) | undefined
}) {
  return (
    <>
      {parts.post ? <ChannelPostMeta post={parts.post} report={visible} /> : null}
      {parts.edited ? <span className="tg-bubble__edited">{t('w.message.c36776')}</span> : null}
      <time className="tg-bubble__time">{parts.time}</time>
      {parts.delivery === null ? null : visible && parts.delivery === 'failed' && onRetry ? (
        <button
          type="button"
          className="tg-bubble__delivery tg-bubble__delivery--retry"
          data-delivery={parts.delivery}
          aria-label={t('w.ux.retrySend')}
          title={t('w.ux.retrySend')}
          onClick={(event) => {
            event.stopPropagation()
            onRetry()
          }}
        >
          <DeliveryIcon delivery={parts.delivery} />
        </button>
      ) : visible && (parts.delivery === 'sent' || parts.delivery === 'read') && onViewReadReceipts ? (
        <button
          type="button"
          className="tg-bubble__delivery tg-bubble__delivery--reads"
          data-delivery={parts.delivery}
          aria-label="查看已读详情"
          title="查看已读详情"
          onClick={(event) => {
            event.stopPropagation()
            onViewReadReceipts()
          }}
        >
          {parts.readBadge ? <span className="tg-bubble__read-count">{parts.readBadge}</span> : null}
          <DeliveryIcon delivery={parts.delivery} />
        </button>
      ) : (
        <span className="tg-bubble__delivery" data-delivery={parts.delivery}>
          {parts.readBadge ? <span className="tg-bubble__read-count">{parts.readBadge}</span> : null}
          <DeliveryIcon delivery={parts.delivery} />
        </span>
      )}
    </>
  )
}

export function MessageMeta({
  parts,
  overlay,
  dateTime,
  onRetry,
  onViewReadReceipts,
}: {
  parts: MetaParts
  overlay: boolean
  dateTime: string
  onRetry?: (() => void) | undefined
  onViewReadReceipts?: (() => void) | undefined
}) {
  return (
    <span
      className="tg-bubble__meta"
      data-overlay={overlay ? '' : undefined}
      role="note"
      aria-label={parts.label}
      title={dateTime}
    >
      <MetaInner parts={parts} visible onRetry={onRetry} onViewReadReceipts={onViewReadReceipts} />
    </span>
  )
}

export function MetaSpacer({ parts }: { parts: MetaParts }) {
  return (
    <span className="tg-bubble__meta-spacer" aria-hidden="true">
      <MetaInner parts={parts} />
    </span>
  )
}
