/** Client API & live WS store for EchoChat AI Intelligence features. */
import { createStore } from 'zustand/vanilla'
import { authStore, selectToken } from '@tg/core'
import { browserFetch } from '../../app/platform'

export interface ChatTopicItem {
  topic: string
  weight: number
  summary: string
}

export interface ChatDecisionItem {
  title: string
  detail: string
  source_message_ids: string[]
}

export interface ChatOpenQuestionItem {
  question: string
  asked_by: string
  source_message_id?: string | null
}

export interface ChatActionItem {
  title: string
  assignee: string
  urgency: string
  source_message_id?: string | null
}

export interface ChatAnalysisSnapshot {
  room_id: string
  summary: string
  topics: ChatTopicItem[]
  decisions: ChatDecisionItem[]
  open_questions: ChatOpenQuestionItem[]
  action_items: ChatActionItem[]
  mood_label: string
  mood_summary: string
  through_message_id?: string | null
  message_count_analyzed: number
  model_used: string
  updated_at: string
  is_stale: boolean
  new_messages_since: number
}

export interface ChatAiInsight {
  id: string
  room_id: string
  kind: string
  title: string
  body: string
  suggested_prompts: string[]
  source_message_ids: string[]
  confidence: number
  status: string
  triggered_by: string
  created_at: string
}

export interface HybridAskCitation {
  label: string
  message_id: string
  sender: string
  snippet: string
  created_at: string
  score: number
}

export interface HybridAskResponse {
  answer: string
  citations: HybridAskCitation[]
  retrieval_mode: string
  memory_used: boolean
  model_used: string
  latency_ms: number
}

export interface ComposerAssistRequest {
  mode: 'smart_reply' | 'rewrite' | 'topic_starters'
  draft?: string
  tone?: string
  reply_to_message_id?: string | null
}

export interface ComposerAssistResponse {
  mode: string
  suggestions: string[]
  rewritten_draft: string | null
  rationale: string
  model_used: string
  latency_ms: number
}

export interface ChatAiStatus {
  enabled: boolean
  status: 'disabled' | 'missing_credentials' | 'ready'
  policy_mode: string
  proactive_enabled: boolean
  composer_assist_enabled: boolean
  active_insights_count: number
  has_analysis: boolean
}

async function req<T>(path: string, init?: RequestInit): Promise<T> {
  const token = selectToken(authStore.getState())
  const headers: Record<string, string> = {
    ...(token ? { Authorization: `Bearer ${token}` } : {}),
    ...(init?.body ? { 'Content-Type': 'application/json' } : {}),
  }
  const resp = await browserFetch(path, { ...init, headers })
  if (!resp.ok) {
    const text = await resp.text().catch(() => '')
    throw new Error(text || `HTTP ${resp.status}`)
  }
  if (resp.status === 204) return undefined as T
  return resp.json() as Promise<T>
}

export const aiIntelligenceApi = {
  status: (chatId: string) => req<ChatAiStatus>(`/api/chats/${encodeURIComponent(chatId)}/ai/status`),
  getAnalysis: (chatId: string) =>
    req<ChatAnalysisSnapshot | null>(`/api/chats/${encodeURIComponent(chatId)}/ai/analysis`),
  refreshAnalysis: (chatId: string) =>
    req<ChatAnalysisSnapshot>(`/api/chats/${encodeURIComponent(chatId)}/ai/analysis/refresh`, { method: 'POST' }),
  ask: (chatId: string, question: string) =>
    req<HybridAskResponse>(`/api/chats/${encodeURIComponent(chatId)}/ai/ask`, {
      method: 'POST',
      body: JSON.stringify({ question }),
    }),
  listInsights: (chatId: string) => req<ChatAiInsight[]>(`/api/chats/${encodeURIComponent(chatId)}/ai/insights`),
  generateInsight: (chatId: string) =>
    req<ChatAiInsight>(`/api/chats/${encodeURIComponent(chatId)}/ai/insights/generate`, { method: 'POST' }),
  dismissInsight: (chatId: string, insightId: string) =>
    req<void>(`/api/chats/${encodeURIComponent(chatId)}/ai/insights/${encodeURIComponent(insightId)}/dismiss`, {
      method: 'POST',
    }),
  composerAssist: (chatId: string, body: ComposerAssistRequest) =>
    req<ComposerAssistResponse>(`/api/chats/${encodeURIComponent(chatId)}/ai/composer-assist`, {
      method: 'POST',
      body: JSON.stringify(body),
    }),
}

interface AiInsightStoreState {
  byChat: Record<string, ChatAiInsight[]>
  assistOpenChatId: string
  setInsights(chatId: string, list: ChatAiInsight[]): void
  pushInsight(chatId: string, insight: ChatAiInsight): void
  removeInsight(chatId: string, insightId: string): void
  toggleComposerAssist(chatId: string): void
  closeComposerAssist(): void
}

const EMPTY_INSIGHTS: ChatAiInsight[] = []

export const selectChatInsights =
  (chatId: string) =>
  (s: AiInsightStoreState): ChatAiInsight[] =>
    s.byChat[chatId] ?? EMPTY_INSIGHTS

export const aiInsightStore = createStore<AiInsightStoreState>()((set) => ({
  byChat: {},
  assistOpenChatId: '',
  setInsights: (chatId, list) => set((s) => ({ byChat: { ...s.byChat, [chatId]: list } })),
  pushInsight: (chatId, insight) =>
    set((s) => {
      const prev = s.byChat[chatId] ?? []
      if (prev.some((i) => i.id === insight.id)) return s
      return { byChat: { ...s.byChat, [chatId]: [insight, ...prev].slice(0, 8) } }
    }),
  removeInsight: (chatId, insightId) =>
    set((s) => ({
      byChat: {
        ...s.byChat,
        [chatId]: (s.byChat[chatId] ?? []).filter((i) => i.id !== insightId),
      },
    })),
  toggleComposerAssist: (chatId) =>
    set((s) => ({ assistOpenChatId: s.assistOpenChatId === chatId ? '' : chatId })),
  closeComposerAssist: () => set({ assistOpenChatId: '' }),
}))
