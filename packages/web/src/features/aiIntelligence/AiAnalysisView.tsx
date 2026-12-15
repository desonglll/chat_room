import type { ChatAnalysisSnapshot } from './aiIntelligenceApi'

const MOOD_LABELS: Record<string, string> = {
  collaborative: '高效协作',
  energetic: '热烈活跃',
  focused: '专注深入',
  tense: '观点分歧',
  casual: '轻松闲聊',
  quiet: '安静平稳',
  neutral: '平和中性',
}

const URGENCY_LABELS: Record<string, { label: string; cls: string }> = {
  high: { label: '高优', cls: 'tg-ai-priority--high' },
  medium: { label: '中优', cls: 'tg-ai-priority--medium' },
  low: { label: '低优', cls: 'tg-ai-priority--low' },
}

interface Props {
  analysis: ChatAnalysisSnapshot | null
  loading: boolean
  onRefresh(): void
  onFillComposer(text: string): void
}

export function AiAnalysisView({ analysis, loading, onRefresh, onFillComposer }: Props) {
  return (
    <>
      <div className="tg-ai-status-bar">
        <span className="tg-ai-status-bar__meta">
          {analysis && (
            <span
              className={`tg-ai-status-dot ${analysis.is_stale ? 'tg-ai-status-dot--stale' : ''}`}
              aria-hidden="true"
            />
          )}
          <span>
            {analysis
              ? `已分析 ${analysis.message_count_analyzed} 条 · ${analysis.is_stale ? `新增 ${analysis.new_messages_since} 条待更新` : '已同步'}`
              : '尚未生成会话记忆快照'}
          </span>
        </span>
        <button type="button" className="tg-ai-btn" disabled={loading} onClick={onRefresh}>
          {loading ? '分析中…' : analysis ? '增量刷新' : '开始分析'}
        </button>
      </div>

      {!analysis && !loading && (
        <div className="tg-ai-empty">
          点击「开始分析」，AI 将增量提炼当前会话的核心摘要、活跃主题、已达成决策、未决问题与待办事项。
        </div>
      )}

      {analysis && (
        <>
          <div className="tg-ai-card tg-ai-card--tint">
            <div className="tg-ai-card__label">
              <span>核心摘要</span>
              <span className="tg-ai-mood-pill">{MOOD_LABELS[analysis.mood_label] ?? analysis.mood_label}</span>
            </div>
            <p className="tg-ai-card__summary">{analysis.summary}</p>
            {analysis.mood_summary && <p className="tg-ai-card__footnote">氛围：{analysis.mood_summary}</p>}
          </div>

          {analysis.topics.length > 0 && (
            <div className="tg-ai-card">
              <div className="tg-ai-card__label">
                <span>活跃主题</span>
                <span>点击带入回复</span>
              </div>
              <div className="tg-ai-chips">
                {analysis.topics.map((topic, i) => (
                  <button
                    key={i}
                    type="button"
                    className="tg-ai-chip"
                    title={topic.summary}
                    onClick={() => onFillComposer(`关于「${topic.topic}」，我们进一步同步下：`)}
                  >
                    #{topic.topic}
                  </button>
                ))}
              </div>
            </div>
          )}

          {analysis.decisions.length > 0 && (
            <div className="tg-ai-card">
              <div className="tg-ai-card__label">
                <span>已达成决策</span>
                <span>{analysis.decisions.length} 项</span>
              </div>
              <div className="tg-ai-list">
                {analysis.decisions.map((d, i) => (
                  <div key={i} className="tg-ai-decision">
                    <span className="tg-ai-decision__dot" aria-hidden="true" />
                    <div>
                      <div className="tg-ai-decision__title">{d.title}</div>
                      {d.detail && <div className="tg-ai-decision__detail">{d.detail}</div>}
                    </div>
                  </div>
                ))}
              </div>
            </div>
          )}

          {analysis.open_questions.length > 0 && (
            <div className="tg-ai-card">
              <div className="tg-ai-card__label">
                <span>未决问题</span>
                <span>点击快速回复</span>
              </div>
              <div className="tg-ai-list">
                {analysis.open_questions.map((q, i) => (
                  <button
                    key={i}
                    type="button"
                    className="tg-ai-question-btn"
                    onClick={() => onFillComposer(`回复关于「${q.question}」：`)}
                  >
                    <span>{q.question}</span>
                    <span className="tg-ai-question-btn__arrow" aria-hidden="true">
                      ↗
                    </span>
                  </button>
                ))}
              </div>
            </div>
          )}

          {analysis.action_items.length > 0 && (
            <div className="tg-ai-card">
              <div className="tg-ai-card__label">
                <span>待办行动项</span>
                <span>{analysis.action_items.length} 项</span>
              </div>
              <div className="tg-ai-list">
                {analysis.action_items.map((a, i) => {
                  const badge = URGENCY_LABELS[a.urgency.toLowerCase()] ?? {
                    label: a.urgency,
                    cls: 'tg-ai-priority--low',
                  }
                  return (
                    <div key={i} className="tg-ai-action-row">
                      <span className={`tg-ai-priority ${badge.cls}`}>{badge.label}</span>
                      <div>
                        <strong>{a.title}</strong>
                        {a.assignee && <span style={{ color: 'var(--tg-text-secondary)' }}> · {a.assignee}</span>}
                      </div>
                    </div>
                  )
                })}
              </div>
            </div>
          )}
        </>
      )}
    </>
  )
}
