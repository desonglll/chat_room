import { useEffect, useState } from 'react'
import { composerStore } from '@tg/core'
import { IconButton } from '@tg/ui'
import { useStore } from 'zustand/react'
import { showToast } from '../../app/toast'
import { jumpInChat } from '../chat/chatJumpBus'
import { AiAnalysisView } from './AiAnalysisView'
import {
  aiInsightStore,
  aiIntelligenceApi,
  selectChatInsights,
  type ChatAnalysisSnapshot,
  type HybridAskResponse,
} from './aiIntelligenceApi'
import './aiIntelligence.css'

interface Props {
  chatId: string
  onClose(): void
}

const STARTER_QUESTIONS = ['总结最近达成的关键结论', '还有哪些未解决的问题？', '列出每个人的待办事项']

function SparkleGlyph() {
  return (
    <svg
      className="tg-ai-panel__sparkle"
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
      <path d="M12 3l1.9 5.1L19 10l-5.1 1.9L12 17l-1.9-5.1L5 10l5.1-1.9L12 3z" />
      <path d="M19 15l.9 2.1L22 18l-2.1.9L19 21l-.9-2.1L16 18l2.1-.9L19 15z" />
    </svg>
  )
}

function CloseGlyph() {
  return (
    <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
      <path d="M18 6L6 18M6 6l12 12" strokeLinecap="round" />
    </svg>
  )
}

export function AiAnalystPanel({ chatId, onClose }: Props) {
  const [tab, setTab] = useState<'analysis' | 'ask' | 'insights'>('analysis')
  const [analysis, setAnalysis] = useState<ChatAnalysisSnapshot | null>(null)
  const [loadingAnalysis, setLoadingAnalysis] = useState(false)
  const [question, setQuestion] = useState('')
  const [asking, setAsking] = useState(false)
  const [askHistory, setAskHistory] = useState<Array<{ q: string; res: HybridAskResponse }>>([])
  const [generatingInsight, setGeneratingInsight] = useState(false)
  const insights = useStore(aiInsightStore, selectChatInsights(chatId))

  useEffect(() => {
    let active = true
    aiIntelligenceApi
      .getAnalysis(chatId)
      .then((snap) => {
        if (active) setAnalysis(snap)
      })
      .catch(() => undefined)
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

  const refreshAnalysis = async () => {
    setLoadingAnalysis(true)
    try {
      const snap = await aiIntelligenceApi.refreshAnalysis(chatId)
      setAnalysis(snap)
      showToast('会话滚动记忆分析已更新', 'success')
    } catch (err) {
      showToast((err as Error).message || '分析失败，请检查管理后台 AI 网关配置', 'error')
    } finally {
      setLoadingAnalysis(false)
    }
  }

  const runAsk = async (raw: string) => {
    const q = raw.trim()
    if (!q || asking) return
    setAsking(true)
    try {
      const res = await aiIntelligenceApi.ask(chatId, q)
      setAskHistory((prev) => [{ q, res }, ...prev])
      setQuestion('')
    } catch (err) {
      showToast((err as Error).message || '问答失败', 'error')
    } finally {
      setAsking(false)
    }
  }

  const handleGenerateInsight = async () => {
    setGeneratingInsight(true)
    try {
      const created = await aiIntelligenceApi.generateInsight(chatId)
      aiInsightStore.getState().pushInsight(chatId, created)
      showToast('已生成新的话题与洞察推送', 'success')
    } catch (err) {
      showToast((err as Error).message || '生成洞察失败', 'error')
    } finally {
      setGeneratingInsight(false)
    }
  }

  const fillComposer = (text: string) => {
    composerStore.getState().setDraftText(chatId, text)
    showToast('已填入输入框', 'success')
  }

  return (
    <aside className="tg-info tg-ai-panel" aria-label="AI 会话智能分析">
      <div className="tg-ai-panel__head">
        <h2 className="tg-ai-panel__title">
          <SparkleGlyph />
          <span>AI 会话分析师</span>
        </h2>
        <IconButton label="关闭 AI 会话分析师" variant="plain" onClick={onClose}>
          <CloseGlyph />
        </IconButton>
      </div>

      <div className="tg-ai-panel__tabs" role="tablist" aria-label="AI 分析模式">
        <button
          type="button"
          role="tab"
          aria-selected={tab === 'analysis'}
          className={`tg-ai-tab ${tab === 'analysis' ? 'tg-ai-tab--active' : ''}`}
          onClick={() => setTab('analysis')}
        >
          全局记忆
        </button>
        <button
          type="button"
          role="tab"
          aria-selected={tab === 'ask'}
          className={`tg-ai-tab ${tab === 'ask' ? 'tg-ai-tab--active' : ''}`}
          onClick={() => setTab('ask')}
        >
          RAG 问答
        </button>
        <button
          type="button"
          role="tab"
          aria-selected={tab === 'insights'}
          className={`tg-ai-tab ${tab === 'insights' ? 'tg-ai-tab--active' : ''}`}
          onClick={() => setTab('insights')}
        >
          <span>主动话题</span>
          {insights.length > 0 && <span className="tg-ai-tab__count">{insights.length}</span>}
        </button>
      </div>

      <div className="tg-ai-panel__body">
        {tab === 'analysis' && (
          <AiAnalysisView
            analysis={analysis}
            loading={loadingAnalysis}
            onRefresh={() => void refreshAnalysis()}
            onFillComposer={fillComposer}
          />
        )}

        {tab === 'ask' && (
          <>
            <form
              className="tg-ai-ask-form"
              onSubmit={(e) => {
                e.preventDefault()
                void runAsk(question)
              }}
            >
              <input
                className="tg-ai-ask-input"
                placeholder="针对本会话历史内容提问…"
                value={question}
                onChange={(e) => setQuestion(e.target.value)}
              />
              <button type="submit" className="tg-ai-btn" disabled={asking || !question.trim()}>
                {asking ? '检索中…' : '提问'}
              </button>
            </form>

            {askHistory.length === 0 && (
              <div className="tg-ai-card">
                <div className="tg-ai-card__label">试试这样问</div>
                <div className="tg-ai-list">
                  {STARTER_QUESTIONS.map((sample) => (
                    <button
                      key={sample}
                      type="button"
                      className="tg-ai-question-btn"
                      disabled={asking}
                      onClick={() => void runAsk(sample)}
                    >
                      <span>{sample}</span>
                      <span className="tg-ai-question-btn__arrow" aria-hidden="true">
                        →
                      </span>
                    </button>
                  ))}
                </div>
              </div>
            )}

            {askHistory.map((item, idx) => (
              <div key={idx} className="tg-ai-card">
                <div className="tg-ai-card__label">
                  <span>{item.q}</span>
                  <span>{item.res.latency_ms}ms</span>
                </div>
                <p className="tg-ai-card__summary">{item.res.answer}</p>
                {item.res.citations.length > 0 && (
                  <div className="tg-ai-chips">
                    {item.res.citations.map((c) => (
                      <button
                        key={c.message_id}
                        type="button"
                        className="tg-ai-chip"
                        title={`${c.sender}: ${c.snippet}`}
                        onClick={() => jumpInChat(chatId, c.message_id)}
                      >
                        [{c.label}] {c.sender}: {c.snippet.slice(0, 20)}…
                      </button>
                    ))}
                  </div>
                )}
              </div>
            ))}
          </>
        )}

        {tab === 'insights' && (
          <>
            <button
              type="button"
              className="tg-ai-btn"
              disabled={generatingInsight}
              onClick={() => void handleGenerateInsight()}
            >
              {generatingInsight ? '正在洞察对话脉络…' : '生成新的话题与讨论洞察'}
            </button>
            {insights.length === 0 && (
              <div className="tg-ai-empty">
                当前暂无主动话题推送。随着聊天推进 AI 会自动捕捉值得延展的话题，或点击上方按钮立即生成。
              </div>
            )}
            {insights.map((ins) => (
              <div key={ins.id} className="tg-ai-card tg-ai-card--tint">
                <div className="tg-ai-card__label">
                  <span style={{ color: 'var(--tg-text-primary)' }}>{ins.title}</span>
                  <button
                    type="button"
                    className="tg-ai-btn tg-ai-btn--ghost"
                    style={{ padding: '2px 8px', fontSize: 11 }}
                    onClick={() => {
                      aiInsightStore.getState().removeInsight(chatId, ins.id)
                      void aiIntelligenceApi.dismissInsight(chatId, ins.id).catch(() => {})
                    }}
                  >
                    忽略
                  </button>
                </div>
                <p className="tg-ai-card__summary">{ins.body}</p>
                <div className="tg-ai-chips">
                  {ins.suggested_prompts.map((p, i) => (
                    <button key={i} type="button" className="tg-ai-chip" onClick={() => fillComposer(p)}>
                      {p}
                    </button>
                  ))}
                </div>
              </div>
            ))}
          </>
        )}
      </div>
    </aside>
  )
}
