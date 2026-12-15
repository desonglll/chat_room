import { useEffect, useState } from 'react'
import { composerStore } from '@tg/core'
import { useStore } from 'zustand/react'
import { showToast } from '../../app/toast'
import { jumpInChat } from '../chat/chatJumpBus'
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

const MOOD_LABELS: Record<string, string> = {
  collaborative: '高效协作',
  energetic: '热烈活跃',
  focused: '专注深入',
  tense: '观点分歧',
  casual: '轻松闲聊',
  quiet: '安静平稳',
  neutral: '平和中性',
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

  const handleAsk = async (e: React.FormEvent) => {
    e.preventDefault()
    const q = question.trim()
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
    <aside className="tg-ai-panel" aria-label="AI 会话智能分析">
      <div className="tg-ai-panel__head">
        <span className="tg-ai-panel__title">✨ AI 会话分析师</span>
        <button type="button" className="tg-ai-btn tg-ai-btn--ghost" onClick={onClose}>
          关闭
        </button>
      </div>

      <div className="tg-ai-panel__tabs">
        <button
          type="button"
          className={`tg-ai-tab ${tab === 'analysis' ? 'tg-ai-tab--active' : ''}`}
          onClick={() => setTab('analysis')}
        >
          全局记忆
        </button>
        <button
          type="button"
          className={`tg-ai-tab ${tab === 'ask' ? 'tg-ai-tab--active' : ''}`}
          onClick={() => setTab('ask')}
        >
          RAG 问答
        </button>
        <button
          type="button"
          className={`tg-ai-tab ${tab === 'insights' ? 'tg-ai-tab--active' : ''}`}
          onClick={() => setTab('insights')}
        >
          主动话题 ({insights.length})
        </button>
      </div>

      <div className="tg-ai-panel__body">
        {tab === 'analysis' && (
          <>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <span style={{ fontSize: 12, color: 'var(--tg-text-secondary)' }}>
                {analysis
                  ? `已分析 ${analysis.message_count_analyzed} 条 · ${analysis.is_stale ? `新增 ${analysis.new_messages_since} 条待增量更新` : '已同步'}`
                  : '尚未生成会话记忆快照'}
              </span>
              <button type="button" className="tg-ai-btn" disabled={loadingAnalysis} onClick={() => void refreshAnalysis()}>
                {loadingAnalysis ? '分析中…' : analysis ? '增量刷新' : '开始深度分析'}
              </button>
            </div>

            {analysis && (
              <>
                <div className="tg-ai-card">
                  <div className="tg-ai-card__label">
                    <span>核心摘要</span>
                    <span>{MOOD_LABELS[analysis.mood_label] ?? analysis.mood_label}</span>
                  </div>
                  <div style={{ fontSize: 13, lineHeight: 1.55 }}>{analysis.summary}</div>
                  {analysis.mood_summary && (
                    <div style={{ fontSize: 12, color: 'var(--tg-text-secondary)', marginTop: 6 }}>
                      氛围：{analysis.mood_summary}
                    </div>
                  )}
                </div>

                {analysis.topics.length > 0 && (
                  <div className="tg-ai-card">
                    <div className="tg-ai-card__label">活跃主题</div>
                    <div className="tg-ai-chips">
                      {analysis.topics.map((t, i) => (
                        <button
                          key={i}
                          type="button"
                          className="tg-ai-chip"
                          title={t.summary}
                          onClick={() => fillComposer(`关于「${t.topic}」，我们进一步同步下：`)}
                        >
                          #{t.topic}
                        </button>
                      ))}
                    </div>
                  </div>
                )}

                {analysis.decisions.length > 0 && (
                  <div className="tg-ai-card">
                    <div className="tg-ai-card__label">已达成决策 ({analysis.decisions.length})</div>
                    {analysis.decisions.map((d, i) => (
                      <div key={i} style={{ marginBottom: 6, fontSize: 12.5 }}>
                        <strong>• {d.title}</strong>
                        {d.detail && <div style={{ color: 'var(--tg-text-secondary)' }}>{d.detail}</div>}
                      </div>
                    ))}
                  </div>
                )}

                {analysis.open_questions.length > 0 && (
                  <div className="tg-ai-card">
                    <div className="tg-ai-card__label">未决问题（点击可回复）</div>
                    <div className="tg-ai-chips">
                      {analysis.open_questions.map((q, i) => (
                        <button
                          key={i}
                          type="button"
                          className="tg-ai-chip"
                          onClick={() => fillComposer(`回复关于「${q.question}」：`)}
                        >
                          ❓ {q.question}
                        </button>
                      ))}
                    </div>
                  </div>
                )}

                {analysis.action_items.length > 0 && (
                  <div className="tg-ai-card">
                    <div className="tg-ai-card__label">待办行动项 ({analysis.action_items.length})</div>
                    {analysis.action_items.map((a, i) => (
                      <div key={i} style={{ marginBottom: 6, fontSize: 12.5 }}>
                        <span>[{a.urgency}] </span>
                        <strong>{a.title}</strong>
                        {a.assignee && <span style={{ color: 'var(--tg-text-secondary)' }}> · {a.assignee}</span>}
                      </div>
                    ))}
                  </div>
                )}
              </>
            )}
          </>
        )}

        {tab === 'ask' && (
          <>
            <form className="tg-ai-ask-form" onSubmit={(e) => void handleAsk(e)}>
              <input
                className="tg-ai-ask-input"
                placeholder="针对本会话任意历史提问…"
                value={question}
                onChange={(e) => setQuestion(e.target.value)}
              />
              <button type="submit" className="tg-ai-btn" disabled={asking || !question.trim()}>
                {asking ? '检索中…' : '提问'}
              </button>
            </form>

            {askHistory.map((item, idx) => (
              <div key={idx} className="tg-ai-card">
                <div className="tg-ai-card__label">
                  <span>Q: {item.q}</span>
                  <span>{item.res.latency_ms}ms</span>
                </div>
                <div style={{ fontSize: 13, lineHeight: 1.55, whiteSpace: 'pre-wrap' }}>{item.res.answer}</div>
                {item.res.citations.length > 0 && (
                  <div className="tg-ai-chips" style={{ marginTop: 8 }}>
                    {item.res.citations.map((c) => (
                      <button
                        key={c.message_id}
                        type="button"
                        className="tg-ai-chip"
                        title={`${c.sender}: ${c.snippet}`}
                        onClick={() => jumpInChat(chatId, c.message_id)}
                      >
                        [{c.label}] {c.sender}: {c.snippet.slice(0, 22)}…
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
              {generatingInsight ? '正在洞察对话脉络…' : '✨ 立即生成话题与洞察'}
            </button>
            {insights.map((ins) => (
              <div key={ins.id} className="tg-ai-card">
                <div className="tg-ai-card__label">
                  <span>{ins.title}</span>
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
                <div style={{ fontSize: 12.5, lineHeight: 1.5, marginBottom: 8 }}>{ins.body}</div>
                <div className="tg-ai-chips">
                  {ins.suggested_prompts.map((p, i) => (
                    <button key={i} type="button" className="tg-ai-chip" onClick={() => fillComposer(p)}>
                      💬 {p}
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
