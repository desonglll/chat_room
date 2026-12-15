import { describe, expect, test } from 'bun:test'
import { renderToStaticMarkup } from 'react-dom/server'
import { AiAnalystPanel } from './AiAnalystPanel'
import { aiInsightStore, selectChatInsights } from './aiIntelligenceApi'
import { ProactiveInsightBanner } from './ProactiveInsightBanner'

describe('aiInsightStore selector stability (React error #185 regression)', () => {
  test('selectChatInsights returns a referentially stable empty array when chat has no insights', () => {
    const state = aiInsightStore.getState()
    const a = selectChatInsights('unseen-room')(state)
    const b = selectChatInsights('unseen-room')(state)
    expect(Object.is(a, b)).toBe(true)
    expect(a).toEqual([])
  })

  test('ProactiveInsightBanner renders cleanly without infinite update loops', () => {
    expect(renderToStaticMarkup(<ProactiveInsightBanner chatId="unseen-room" />)).toBe('')
  })

  test('AiAnalystPanel carries the tg-info right-pane shell class', () => {
    const html = renderToStaticMarkup(<AiAnalystPanel chatId="room-1" onClose={() => {}} />)
    expect(html).toContain('class="tg-info tg-ai-panel"')
  })
})
