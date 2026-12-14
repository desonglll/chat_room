/**
 * Everything the chat feature layers over the whole workspace, mounted once by the shell
 * (TG-100): the media viewer (TG-105) with forward / delete bound, the forward picker and
 * the delete confirmation. Download is the viewer's own `<a download>` default.
 */
import { lazy, Suspense, useMemo } from 'react'
import { useNavigate } from 'react-router-dom'
import { authStore } from '@tg/core'
import { useStore } from 'zustand/react'
import { isNativeApp } from '../../app/native/detect'
import type { MediaViewerActions } from '../mediaViewer'
import { MediaViewer, mediaViewerStore } from '../mediaViewer'
import { chatDialogsStore, requestDelete, requestForward } from './chatDialogStore'
import { translationStore } from '../contact/translation'

const ForwardDialog = lazy(() => import('./ChatDialogs').then((m) => ({ default: m.ForwardDialog })))
const DeleteConfirmDialog = lazy(() => import('./ChatDialogs').then((m) => ({ default: m.DeleteConfirmDialog })))
const TranslationDialog = lazy(() =>
  import('../contact/TranslationDialog').then((m) => ({ default: m.TranslationDialog })),
)

const viewerChatId = () => mediaViewerStore.getState().request?.chatId ?? ''

export function ChatOverlays() {
  const viewerId = useStore(authStore, (state) => state.session?.user.id ?? '')
  const hasForward = useStore(chatDialogsStore, (state) => state.forward !== null)
  const hasDelete = useStore(chatDialogsStore, (state) => state.remove !== null)
  const hasTranslation = useStore(translationStore, (state) => state.open !== null)
  const navigate = useNavigate()
  const actions = useMemo<MediaViewerActions>(
    () => ({
      onForward: (item) => requestForward(viewerChatId(), [item.messageId]),
      onDelete: (item) => requestDelete(viewerChatId(), [item.messageId]),
      canDelete: (item) => item.senderId === viewerId,
      ...(isNativeApp()
        ? {
            onDownload: (item) => {
              void import('../../app/native/fileActions').then(({ saveOrDownloadFile }) =>
                saveOrDownloadFile({
                  url: item.url,
                  fileName: item.fileName || `${item.messageId}.${item.kind === 'video' ? 'mp4' : 'jpg'}`,
                  mimeType: item.mimeType,
                  mediaKind: item.kind === 'video' ? 'video' : 'image',
                }),
              )
            },
          }
        : {}),
      onJumpToMessage: (item) => {
        const chatId = viewerChatId()
        if (!chatId) return
        void navigate(`/chat/${encodeURIComponent(chatId)}?message=${encodeURIComponent(item.messageId)}`)
      },
    }),
    [viewerId, navigate],
  )
  return (
    <>
      <MediaViewer actions={actions} />
      {hasForward ? (
        <Suspense fallback={null}>
          <ForwardDialog />
        </Suspense>
      ) : null}
      {hasTranslation ? (
        <Suspense fallback={null}>
          <TranslationDialog />
        </Suspense>
      ) : null}
      {hasDelete ? (
        <Suspense fallback={null}>
          <DeleteConfirmDialog />
        </Suspense>
      ) : null}
    </>
  )
}
