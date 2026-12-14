import { localeStore } from '@tg/core'
import { t } from '../../i18n/index'
/**
 * Date-separator copy for a local day number from `localDayKey` (days since the epoch in
 * local wall-clock time). Telegram's rules: 今天 / 昨天 / "9月30日" this year / "2025年9月30日".
 */
const DAY_MS = 86_400_000

const formatters = new Map<string, { monthDay: Intl.DateTimeFormat; fullDate: Intl.DateTimeFormat }>()

function formattersFor(locale: string) {
  let entry = formatters.get(locale)
  if (!entry) {
    entry = {
      monthDay: new Intl.DateTimeFormat(locale, { month: 'long', day: 'numeric', timeZone: 'UTC' }),
      fullDate: new Intl.DateTimeFormat(locale, { year: 'numeric', month: 'long', day: 'numeric', timeZone: 'UTC' }),
    }
    formatters.set(locale, entry)
  }
  return entry
}

export function dayLabel(day: number, today: number): string {
  if (Number.isNaN(day)) return ''
  if (day === today) return t('w.messageList.17e83c')
  if (day === today - 1) return t('w.messageList.59c4fc')
  // `day * DAY_MS` is the UTC instant whose UTC calendar fields ARE the local date.
  const instant = new Date(day * DAY_MS)
  const sameYear = instant.getUTCFullYear() === new Date(today * DAY_MS).getUTCFullYear()
  const { monthDay, fullDate } = formattersFor(localeStore.getState().locale)
  return (sameYear ? monthDay : fullDate).format(instant)
}
