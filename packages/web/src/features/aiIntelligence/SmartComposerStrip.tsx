import { useEffect, useState } from 'react'
import { showToast } from '../../app/toast'
import { aiIntelligenceApi, type ComposerAssistResponse } from './aiIntelligenceApi'
import './aiIntelligence.css'

interface Props {
  chatId: string
  draft: string
  replyToMessageId?: string | null
  onApplyText(next: string): void
  onClose(): void
}

const REWRITE_TONES = [
  { key: 'professional', label: '更专业' },
  { key: 'friendly', label: '更友好' },
  { key: 'concise', label: '更精简' },
  { key: 'expand', label: '补充润色' },
  { key: 'translate_en', label: '译英文' },
  { key: 'translate_zh', label: '译中文' },
]

export function SmartComposerStrip({ chatId, draft, replyToMessageId, onApplyText, onClose }: Props) {
  const hasDraft = draft.trim().length > 0
  const [mode, setMode] = useState<'smart_reply' | 'topic_starters' | 'rewrite'>(
    hasDraft ? 'rewrite' : 'smart_reply',
  )
  const [activeTone, setActiveTone] = useState('professional')
  const [loading, setLoading] = useState(false)
  const [result, setResult] = useState<ComposerAssistResponse | null>(null)

  const runAssist = async (nextMode: 'smart_reply' | 'topic_starters' | 'rewrite', tone = 'professional') => {
    setMode(nextMode)
    setActiveTone(tone)
    setLoading(true)
    try {
      const res = await aiIntelligenceApi.composerAssist(chatId, {
        mode: nextMode,
        draft: draft.trim(),
        tone,
        reply_to_message_id: replyToMessageId ?? null,
      })
      setResult(res)
    } catch (err) {
      showToast((err as Error).message || 'AI 建议暂不可用', 'error')
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    if (!hasDraft) {
      void runAssist('smart_reply')
    }
  }, [chatId])

  return (
    <div className="tg-ai-composer-strip" role="region" aria-label="AI 输入框智能建议">
      <div className="tg-ai-composer-strip__bar">
        <div className="tg-ai-chips">
          <button
            type="button"
            className={`tg-ai-chip ${mode === 'smart_reply' ? 'tg-ai-chip--active' : ''}`}
            disabled={loading}
            onClick={() => void runAssist('smart_reply')}
          >
            智能回复
          </button>
          <button
            type="button"
            className={`tg-ai-chip ${mode === 'topic_starters' ? 'tg-ai-chip--active' : ''}`}
            disabled={loading}
            onClick={() => void runAssist('topic_starters')}
          >
            推荐话题
          </button>
          {hasDraft &&
            REWRITE_TONES.map((t) => (
              <button
                key={t.key}
                type="button"
                className={`tg-ai-chip ${mode === 'rewrite' && activeTone === t.key ? 'tg-ai-chip--active' : ''}`}
                disabled={loading}
                onClick={() => void runAssist('rewrite', t.key)}
              >
                {t.label}
              </button>
            ))}
        </div>
        <button
          type="button"
          className="tg-ai-btn tg-ai-btn--ghost"
          style={{ padding: '3px 9px', fontSize: 11.5 }}
          onClick={onClose}
        >
          收起
        </button>
      </div>

      {loading && <div style={{ fontSize: 12.5, color: 'var(--tg-text-secondary)' }}>AI 正在构思建议…</div>}

      {!loading && result && (
        <>
          {result.rewritten_draft && (
            <button
              type="button"
              className="tg-ai-question-btn"
              onClick={() => {
                onApplyText(result.rewritten_draft!)
                onClose()
              }}
            >
              <span>
                <strong>首选改写：</strong>
                {result.rewritten_draft}
              </span>
              <span className="tg-ai-question-btn__arrow" aria-hidden="true">
                ↵
              </span>
            </button>
          )}
          <div className="tg-ai-chips">
            {result.suggestions.map((item, idx) => (
              <button
                key={idx}
                type="button"
                className="tg-ai-chip"
                onClick={() => {
                  onApplyText(item)
                  onClose()
                }}
              >
                {item}
              </button>
            ))}
          </div>
          {result.rationale && (
            <div style={{ fontSize: 11.5, color: 'var(--tg-text-secondary)' }}>
              {result.rationale} · {result.model_used} ({result.latency_ms}ms)
            </div>
          )}
        </>
      )}
    </div>
  )
}
