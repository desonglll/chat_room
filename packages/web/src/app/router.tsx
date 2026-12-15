/**
 * The routing skeleton (frozen interface §1): `/login`, `/` (shell, empty state) and
 * `/chat/:chatId` (shell with the chat open — route record name `chat`, matching
 * `domain/messageDeepLink`'s default). The server SPA-fallbacks every unmatched path to
 * `index.html`, so these history-mode URLs survive refresh.
 */
import { lazy, Suspense } from 'react'
import type { ReactNode } from 'react'
import { authStore } from '@tg/core'
import { useStore } from 'zustand/react'
import { createBrowserRouter, Navigate, useLocation, useRouteError } from 'react-router-dom'
import { LoginPage } from '../features/auth/LoginPage'
import { EmptyChatState } from '../features/shell/EmptyChatState'
import { WorkspaceShell } from '../features/shell/WorkspaceShell'
const ForumChatRoute = lazy(() =>
  import('../features/forum/ForumRoutes').then((m) => ({ default: m.ForumChatRoute })),
)
const ForumTopicRoute = lazy(() =>
  import('../features/forum/ForumRoutes').then((m) => ({ default: m.ForumTopicRoute })),
)

function safeNextPath(search: string): string {
  const next = new URLSearchParams(search).get('next') ?? ''
  return next.startsWith('/') && !next.startsWith('//') ? next : '/'
}

function RequireSession({ children }: { children: ReactNode }) {
  const authenticated = useStore(authStore, (state) => state.session !== null)
  const location = useLocation()
  if (authenticated) return children
  const target = `${location.pathname}${location.search}`
  const to = target && target !== '/' ? `/login?next=${encodeURIComponent(target)}` : '/login'
  return <Navigate to={to} replace />
}

function AnonymousOnly({ children }: { children: ReactNode }) {
  const authenticated = useStore(authStore, (state) => state.session !== null)
  const location = useLocation()
  return authenticated ? <Navigate to={safeNextPath(location.search)} replace /> : children
}

// TG-806: deep-link and secondary routes load on first visit, not on first paint.
const StickerSetLinkRoute = lazy(() =>
  import('../features/sticker/StickerSetLinkRoute').then((m) => ({ default: m.StickerSetLinkRoute })),
)
const JoinChatRoute = lazy(() =>
  import('../features/inviteLinks/JoinChatRoute').then((m) => ({ default: m.JoinChatRoute })),
)
const PublicChatRoute = lazy(() =>
  import('../features/chatPreview/PublicChatRoute').then((m) => ({ default: m.PublicChatRoute })),
)
const AddContactRoute = lazy(() =>
  import('../features/profile/AddContactRoute').then((m) => ({ default: m.AddContactRoute })),
)
const SavedMessagesRoute = lazy(() =>
  import('../features/savedMessages/SavedMessagesRoute').then((m) => ({ default: m.SavedMessagesRoute })),
)
const ContactsPage = lazy(() => import('../features/contacts/ContactsPage'))
const AdminPage = lazy(() => import('../features/admin/AdminPage'))
const NotificationsPage = lazy(() => import('../features/notifications/NotificationsPage'))

/** A lazy route element; nothing shows while its chunk loads (it is small and local). */
const suspended = (element: ReactNode) => <Suspense fallback={null}>{element}</Suspense>

function RouteErrorFallback() {
  const err = useRouteError()
  const detail = err instanceof Error ? err.message : ''
  return (
    <div
      role="alert"
      style={{
        minHeight: '100dvh',
        display: 'grid',
        placeItems: 'center',
        padding: 24,
        background: 'var(--tg-bg)',
        color: 'var(--tg-text-primary)',
      }}
    >
      <div
        style={{
          maxWidth: 420,
          width: '100%',
          padding: 24,
          borderRadius: 16,
          background: 'var(--tg-surface)',
          border: '1px solid var(--tg-border)',
          display: 'grid',
          gap: 12,
        }}
      >
        <strong style={{ fontSize: 16 }}>页面暂时出现异常</strong>
        {detail ? (
          <p style={{ margin: 0, fontSize: 13, color: 'var(--tg-text-secondary)', wordBreak: 'break-word' }}>
            {detail}
          </p>
        ) : null}
        <div style={{ display: 'flex', gap: 10 }}>
          <button
            type="button"
            onClick={() => window.location.reload()}
            style={{
              padding: '8px 14px',
              borderRadius: 10,
              border: 'none',
              background: 'var(--tg-accent)',
              color: 'var(--tg-text-on-accent)',
              cursor: 'pointer',
            }}
          >
            刷新页面
          </button>
          <button
            type="button"
            onClick={() => {
              window.location.href = '/'
            }}
            style={{
              padding: '8px 14px',
              borderRadius: 10,
              border: '1px solid var(--tg-border)',
              background: 'var(--tg-surface-hover)',
              color: 'var(--tg-text-primary)',
              cursor: 'pointer',
            }}
          >
            返回首页
          </button>
        </div>
      </div>
    </div>
  )
}

export const appRouter = createBrowserRouter([
  {
    path: '/login',
    errorElement: <RouteErrorFallback />,
    element: (
      <AnonymousOnly>
        <LoginPage />
      </AnonymousOnly>
    ),
  },
  {
    path: '/admin',
    errorElement: <RouteErrorFallback />,
    element: (
      <RequireSession>
        <Suspense fallback={null}>
          <AdminPage />
        </Suspense>
      </RequireSession>
    ),
  },
  {
    errorElement: <RouteErrorFallback />,
    element: (
      <RequireSession>
        <WorkspaceShell />
      </RequireSession>
    ),
    children: [
      { path: '/', element: <EmptyChatState /> },
      { path: '/chat/:chatId', element: suspended(<ForumChatRoute />) },
      { path: '/chat/:chatId/topic/:topicId', element: suspended(<ForumTopicRoute />) },
      { path: '/addstickers/:shortName', element: suspended(<StickerSetLinkRoute />) },
      { path: '/joinchat/:token', element: suspended(<JoinChatRoute />) },
      { path: '/public/:username', element: suspended(<PublicChatRoute />) },
      { path: '/add/:username', element: suspended(<AddContactRoute />) },
      { path: '/saved', element: suspended(<SavedMessagesRoute />) },
      // TG-703: notification center.
      {
        path: '/notifications',
        element: (
          <Suspense fallback={null}>
            <NotificationsPage />
          </Suspense>
        ),
      },
      // TG-702: friends, requests, blocklist.
      {
        path: '/contacts',
        element: (
          <Suspense fallback={null}>
            <ContactsPage />
          </Suspense>
        ),
      },
    ],
  },
  { path: '*', element: <Navigate to="/" replace /> },
])
