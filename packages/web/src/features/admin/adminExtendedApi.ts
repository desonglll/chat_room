/** Extended Admin API client for Ant Design full-platform dashboard & runtime AI gateway. */
import { authStore, selectToken } from '@tg/core'
import { browserFetch } from '../../app/platform'

function tokenHeader(): Record<string, string> {
  const token = selectToken(authStore.getState())
  return token ? { Authorization: `Bearer ${token}` } : {}
}

async function req<T>(path: string, init?: RequestInit): Promise<T> {
  const headers: Record<string, string> = {
    ...tokenHeader(),
    ...(init?.body ? { 'Content-Type': 'application/json' } : {}),
  }
  const resp = await browserFetch(path, { ...init, headers: { ...headers, ...(init?.headers as Record<string, string>) } })
  if (!resp.ok) {
    const text = await resp.text().catch(() => '')
    throw new Error(text || `HTTP ${resp.status}`)
  }
  if (resp.status === 204) return undefined as T
  return resp.json() as Promise<T>
}

export interface AiGatewaySettingsView {
  enabled: boolean
  status: 'disabled' | 'missing_credentials' | 'ready'
  provider: 'openai' | 'anthropic' | 'gemini' | 'openai_compatible'
  base_url: string
  has_api_key: boolean
  api_key_masked: string
  chat_model: string
  fast_model: string
  vision_model: string
  embedding_model: string
  embedding_base_url: string
  has_embedding_api_key: boolean
  embedding_api_key_masked: string
  proactive_enabled: boolean
  proactive_cooldown_secs: number
  proactive_min_messages: number
  composer_assist_enabled: boolean
  max_context_messages: number
  request_timeout_secs: number
  system_prompt_extra: string
  updated_at: string
}

export interface UpdateAiGatewayPayload {
  enabled: boolean
  provider: string
  base_url: string
  api_key?: string
  clear_api_key?: boolean
  chat_model: string
  fast_model: string
  vision_model: string
  embedding_model: string
  embedding_base_url: string
  embedding_api_key?: string
  clear_embedding_api_key?: boolean
  proactive_enabled: boolean
  proactive_cooldown_secs: number
  proactive_min_messages: number
  composer_assist_enabled: boolean
  max_context_messages: number
  request_timeout_secs: number
  system_prompt_extra: string
}

export interface TestGatewayResult {
  ok: boolean
  latency_ms: number
  provider: string
  model: string
  reply_preview?: string | null
  error?: string | null
}

export interface AdminUserItem {
  id: string
  username: string
  display_name: string
  avatar_emoji: string
  is_admin: boolean
  has_two_factor: boolean
  is_online: boolean
  disabled_at: string | null
  disabled_reason: string
  active_sessions: number
  message_count: number
  chat_count: number
  created_at: string
}

export interface AdminUsersPage {
  total: number
  page: number
  page_size: number
  items: AdminUserItem[]
}

export interface AdminInviteItem {
  token_hash: string
  expires_at: string
  used_at: string | null
  used_by_username: string | null
  created_by_username: string | null
  created_at: string
}

export interface AdminChatItem {
  id: string
  title: string
  chat_type: string
  username: string | null
  creator_username: string | null
  member_count: number
  message_count: number
  attachment_bytes: number
  is_locked: boolean
  locked_at: string | null
  lock_scope: string | null
  deleted_at: string | null
  ai_policy_mode: string
  last_message_at: string | null
  created_at: string
}

export interface AdminChatsPage {
  total: number
  page: number
  page_size: number
  items: AdminChatItem[]
}

export interface PlatformTelemetry {
  storage_by_category: Array<{ category: string; count: number; bytes: number }>
  push_by_transport: Array<{ transport: string; device_platform: string; count: number }>
  push_queue: {
    pending_delivery_jobs: number
    pending_message_jobs: number
    total_subscriptions: number
  }
  ai_summary: {
    gateway_status: string
    provider: string
    chat_model: string
    fast_model: string
    total_runs_24h: number
    failed_runs_24h: number
    total_tokens_24h: number
    total_cost_micros_24h: number
    analyzed_chats: number
    active_insights: number
  }
  activity_7d: Array<{ day: string; messages: number; new_users: number; ai_runs: number }>
  top_ai_users: Array<{ username: string; runs: number; total_tokens: number; estimated_cost_micros: number }>
}

export interface AiGovernanceSettings {
  max_concurrent_runs: number
  daily_user_token_limit: number | null
  daily_room_token_limit: number | null
  allowlist_enabled: boolean
  models: Array<{
    id: string
    label: string
    provider: string
    model: string
    ready: boolean
    allowed: boolean
    input_price_micros_per_million: number
    output_price_micros_per_million: number
  }>
  updated_at: string
}

export interface AiUsageReport {
  group_by: string
  from: string
  to: string
  items: Array<{
    key: string
    label: string
    runs: number
    completed_runs: number
    failed_runs: number
    input_tokens: number
    output_tokens: number
    total_tokens: number
    duration_ms: number
    estimated_cost_micros: number
  }>
}

export interface AuditEventItem {
  id: string
  scope: string
  room_id: string | null
  actor_user_id: string
  actor_username: string
  event_type: string
  target_type: string | null
  target_id: string | null
  details: Record<string, string>
  created_at: string
}

export const adminExtendedApi = {
  telemetry: () => req<PlatformTelemetry>('/api/admin/platform-telemetry'),
  users: (params: { search?: string; status?: string; page?: number; page_size?: number }) => {
    const q = new URLSearchParams()
    if (params.search) q.set('search', params.search)
    if (params.status) q.set('status', params.status)
    q.set('page', String(params.page ?? 1))
    q.set('page_size', String(params.page_size ?? 20))
    return req<AdminUsersPage>(`/api/admin/users?${q}`)
  },
  updateUserStatus: (userId: string, disabled: boolean, reason: string) =>
    req<void>(`/api/admin/users/${userId}/status`, {
      method: 'PUT',
      body: JSON.stringify({ disabled, reason }),
    }),
  revokeUserSessions: (userId: string) =>
    req<{ revoked_sessions: number }>(`/api/admin/users/${userId}/sessions`, { method: 'DELETE' }),
  listInvites: () => req<AdminInviteItem[]>('/api/admin/registration-invites'),
  revokeInvite: (inviteId: string) =>
    req<void>(`/api/admin/registration-invites/${inviteId}`, { method: 'DELETE' }),
  chats: (params: { search?: string; chat_type?: string; status?: string; page?: number; page_size?: number }) => {
    const q = new URLSearchParams()
    if (params.search) q.set('search', params.search)
    if (params.chat_type) q.set('chat_type', params.chat_type)
    if (params.status) q.set('status', params.status)
    q.set('page', String(params.page ?? 1))
    q.set('page_size', String(params.page_size ?? 20))
    return req<AdminChatsPage>(`/api/admin/chats?${q}`)
  },
  softDeleteChat: (chatId: string) => req<void>(`/api/admin/chats/${chatId}`, { method: 'DELETE' }),
  restoreChat: (chatId: string) => req<void>(`/api/admin/chats/${chatId}/restore`, { method: 'POST' }),
  setRoomLock: (roomId: string, locked: boolean) =>
    req<unknown>(`/api/admin/room-locks/${roomId}`, { method: 'PUT', body: JSON.stringify({ locked }) }),
  getAiGateway: () => req<AiGatewaySettingsView>('/api/admin/ai-gateway'),
  updateAiGateway: (payload: UpdateAiGatewayPayload) =>
    req<AiGatewaySettingsView>('/api/admin/ai-gateway', { method: 'PUT', body: JSON.stringify(payload) }),
  testAiGateway: (payload: { provider?: string; base_url?: string; api_key?: string | undefined; chat_model?: string }) =>
    req<TestGatewayResult>('/api/admin/ai-gateway/test', { method: 'POST', body: JSON.stringify(payload) }),
  fetchGatewayModels: (payload: { provider?: string; base_url?: string; api_key?: string | undefined }) =>
    req<{ models: string[]; source_url: string }>('/api/admin/ai-gateway/models', {
      method: 'POST',
      body: JSON.stringify(payload),
    }),
  getAiGovernance: () => req<AiGovernanceSettings>('/api/admin/ai-governance'),
  updateAiGovernance: (payload: {
    max_concurrent_runs: number
    daily_user_token_limit: number | null
    daily_room_token_limit: number | null
    allowlist_enabled: boolean
    models: Array<{ id: string; allowed: boolean; input_price_micros_per_million: number; output_price_micros_per_million: number }>
  }) => req<AiGovernanceSettings>('/api/admin/ai-governance', { method: 'PATCH', body: JSON.stringify(payload) }),
  getAiUsage: (groupBy: 'feature' | 'model' | 'room' | 'user') =>
    req<AiUsageReport>(`/api/admin/ai-usage?group_by=${groupBy}`),
  probeVector: () => req<unknown>('/api/admin/vector/probe', { method: 'POST' }),
  syncIndexes: () => req<unknown>('/api/admin/indexes/sync', { method: 'POST' }),
  auditEvents: (params: { scope?: string; actor?: string; event_type?: string; limit?: number }) => {
    const q = new URLSearchParams()
    if (params.scope) q.set('scope', params.scope)
    if (params.actor) q.set('actor', params.actor)
    if (params.event_type) q.set('event_type', params.event_type)
    q.set('limit', String(params.limit ?? 50))
    return req<{ items: AuditEventItem[]; next_cursor: string | null }>(`/api/admin/audit-events?${q}`)
  },
}

export function formatBytes(bytes: number): string {
  if (bytes <= 0) return '0 B'
  const units = ['B', 'KB', 'MB', 'GB', 'TB']
  let val = bytes
  let i = 0
  while (val >= 1024 && i < units.length - 1) {
    val /= 1024
    i++
  }
  return `${val >= 10 || i === 0 ? val.toFixed(0) : val.toFixed(1)} ${units[i]}`
}
