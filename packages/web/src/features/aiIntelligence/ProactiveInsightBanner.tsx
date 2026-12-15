import { useEffect } from 'react'
import { composerStore } from '@tg/core'
import { useStore } from 'zustand/react'
import { showToast } from '../../app/toast'
import { aiInsightStore, aiIntelligenceApi, selectChatInsights } from './aiIntelligenceApi'
import './aiIntelligence.css'

interface Props {
  chatId: string
}

export function ProactiveInsightBanner({ chatId }: Props) {
  const insights = useStore(aiInsightStore, selectChatInsights(chatId))
  const latest = insights[0] ?? null

  useEffect(() => {
    let active = true
    aiIntelligenceApi
      .listInsights(chatId)
      .then((list) => {
        if (active) aiInsightStore.getState().setInsights(chatId, list)
      })
      .catch(() => undefined)
    return () => {
      active = false
    }
  }, [chatId])

  if (!latest) return null

  const handleDismiss = () => {
    aiInsightStore.getState().removeInsight(chatId, latest.id)
    void aiIntelligenceApi.dismissInsight(chatId, latest.id).catch(() => {})
  }

  const handlePickPrompt = (prompt: string) => {
    composerStore.getState().setDraftText(chatId, prompt)
    showToast('话题已填入输入框', 'success')
  }

  return (
    <div className="tg-ai-banner" role="region" aria-label="AI 主动话题洞察">
      <div className="tg-ai-banner__top">
        <span className="tg-ai-banner__title">✨ {latest.title}</span>
        <button
          type="button"
          className="tg-ai-btn tg-ai-btn--ghost"
          style={{ padding: '2px 8px', fontSize: 11 }}
          onClick={handleDismiss}
        >
          关闭
        </button>
      </div>
      <div className="tg-ai-banner__body">{latest.body}</div>
      {latest.suggested_prompts.length > 0 && (
        <div className="tg-ai-chips">
          {latest.suggested_prompts.map((prompt, idx) => (
            <button
              key={idx}
              type="button"
              className="tg-ai-chip"
              onClick={() => handlePickPrompt(prompt)}
            >
              💬 {prompt}
            </button>
          ))}
        </div>
      )}
    </div>
  )
}
