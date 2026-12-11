/**
 * Account/session endpoints (`/api/users/*`). Rewritten from `web/src/accountAuthApi.ts`
 * and the account half of `web/src/api.ts` on the shared `ApiClient` (TG-011).
 */
import type { AuthSession, PendingGroupInvitation, UpdateProfilePayload, User } from '../types'
import type { ApiClient } from './http'
import { encodePathSegment, QueryParams } from './http'
import type { SocialUser } from './social'

export interface UsernameCheckResponse {
  available: boolean
  normalized: string
  reason?: string
}

async function authenticate(
  client: ApiClient,
  endpoint: 'register' | 'login',
  username: string,
  password: string,
  inviteToken?: string,
): Promise<AuthSession> {
  return client.json<AuthSession>('POST', `/api/users/${endpoint}`, {
    body: { username, password, invite_token: inviteToken || undefined },
  })
}

export function registerUser(
  client: ApiClient,
  username: string,
  password: string,
  inviteToken = '',
): Promise<AuthSession> {
  return authenticate(client, 'register', username, password, inviteToken)
}

export function loginUser(client: ApiClient, username: string, password: string): Promise<AuthSession> {
  return authenticate(client, 'login', username, password)
}

export async function logoutUser(client: ApiClient, token: string): Promise<void> {
  // A 401 means the session is already gone — that is a successful logout.
  await client.request('POST', '/api/users/logout', { token, allowStatuses: [401] })
}

export function getCurrentUser(client: ApiClient, token: string): Promise<User> {
  return client.json<User>('GET', '/api/users/me', { token })
}

export function updateCurrentUser(client: ApiClient, token: string, payload: UpdateProfilePayload): Promise<User> {
  return client.json<User>('PATCH', '/api/users/me', { token, body: payload })
}

export function checkUsername(client: ApiClient, username: string, token = ''): Promise<UsernameCheckResponse> {
  const q = new QueryParams()
  q.set('username', username)
  return client.json<UsernameCheckResponse>('GET', `/api/users/username/check${q.toString()}`, token ? { token } : {})
}

export function updateUsername(client: ApiClient, token: string, username: string): Promise<User> {
  return client.json<User>('PUT', '/api/users/me/username', { token, body: { username } })
}

export function lookupUserByUsername(client: ApiClient, token: string, username: string): Promise<SocialUser> {
  return client.json<SocialUser>('GET', `/api/users/by-username/${encodePathSegment(username)}`, { token })
}

export function listMyInvitations(client: ApiClient, token: string): Promise<PendingGroupInvitation[]> {
  return client.json<PendingGroupInvitation[]>('GET', '/api/users/me/invitations', { token })
}

export async function declineMyInvitation(client: ApiClient, token: string, roomId: string): Promise<void> {
  await client.request('DELETE', `/api/users/me/invitations/${encodePathSegment(roomId)}`, { token })
}

/** TG-704: the server signs out every other session of the account after a change. */
export async function changePassword(
  client: ApiClient,
  token: string,
  currentPassword: string,
  newPassword: string,
): Promise<void> {
  await client.request('PUT', '/api/users/me/password', {
    token,
    body: { current_password: currentPassword, new_password: newPassword },
  })
}

/** TG-704: permanently delete the signed-in account (password confirmed by the server). */
export async function deleteAccount(client: ApiClient, token: string, currentPassword: string): Promise<void> {
  await client.request('DELETE', '/api/users/me', { token, body: { current_password: currentPassword } })
}
