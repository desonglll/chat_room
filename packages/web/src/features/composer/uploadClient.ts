/**
 * Attachment upload client supporting:
 * 1. Instant deduplication (same-user SHA-256 hit -> zero bytes uploaded)
 * 2. Aliyun OSS V4 presigned Single-PUT direct upload with real-time XHR byte progress
 * 3. Aliyun OSS V4 presigned Multipart concurrent direct upload with live aggregate progress
 * 4. Automatic fallback to resumable server chunked upload with stall watchdog & retry
 * 5. Cooperative cancellation (`AbortSignal`) and session cleanup
 */
import type { FetchLike, StoredMessage } from '@tg/core'
import { UPLOAD_CHUNK_SIZE } from '@tg/core'
import { browserFetch } from '../../app/platform'
import { t } from '../../i18n/index'
import { compressPhotoForUpload } from './compressPhoto'
import {
  abortIfNeeded,
  MAX_RETRIES,
  putDirectMultipart,
  putDirectSingle,
  sleepWithAbort,
  type CompletedUploadPart,
  type DirectUploadTarget,
  type UploadSource,
} from './directUpload'
import { sha256HexOfSource } from './hashBlob'
import { fetchPut, xhrPut, type UploadPutFn } from './xhrUpload'

export type { UploadSource }

export interface UploadRequest {
  chatId: string
  token: string
  file: UploadSource
  caption: string
  replyTo: string | null
  topicId?: string | null | undefined
  /** Resize & re-encode large raster photos in normal photo mode (false for "send as file"). */
  compressPhoto?: boolean
  onProgress(uploadedBytes: number, totalBytes: number): void
  signal?: AbortSignal
  chunkSize?: number
  /** Optional PUT transport seam for tests; browsers default to XHR for real byte progress. */
  put?: UploadPutFn
}

interface CreateUploadSessionResponse {
  upload_id: string
  received_bytes: number
  deduplicated?: boolean
  direct_upload?: DirectUploadTarget | null
}

export interface UploadedSession {
  uploadId: string
  ossUploadId?: string
  parts?: CompletedUploadPart[]
}

export class UploadError extends Error {
  constructor(
    message: string,
    readonly status: number,
  ) {
    super(message)
    this.name = 'UploadError'
  }
}

const CREATE_ERRORS: Record<number, string> = {
  get 413() {
    return t('w.composer.f9c82d')
  },
  get 409() {
    return t('w.composer.c34ca0')
  },
  get 403() {
    return t('w.composer.6a85fa')
  },
}

const COMPLETE_TIMEOUT_MS = 60_000

function resolvePutTransport(fetchImpl: FetchLike, override?: UploadPutFn): UploadPutFn {
  if (override) return override
  if (fetchImpl === browserFetch && typeof XMLHttpRequest !== 'undefined') return xhrPut
  return fetchPut(fetchImpl)
}

async function fetchWithTimeout(
  fetchImpl: FetchLike,
  url: string,
  init: RequestInit,
  timeoutMs: number,
  parentSignal?: AbortSignal,
): Promise<Response> {
  if (typeof AbortController === 'undefined') return fetchImpl(url, init)
  const controller = new AbortController()
  let timedOut = false
  const timer = setTimeout(() => {
    timedOut = true
    controller.abort()
  }, timeoutMs)
  const onParentAbort = () => controller.abort()
  parentSignal?.addEventListener('abort', onParentAbort, { once: true })
  try {
    return await fetchImpl(url, { ...init, signal: controller.signal })
  } catch (error) {
    if (timedOut) throw new UploadError(t('w.composer.abaa57'), 408)
    throw error
  } finally {
    clearTimeout(timer)
    parentSignal?.removeEventListener('abort', onParentAbort)
  }
}

async function prepareUploadFile(file: UploadSource, compress?: boolean): Promise<UploadSource> {
  if (!compress || typeof File === 'undefined' || !(file instanceof File)) return file
  return compressPhotoForUpload(file)
}

export async function uploadAttachment(fetchImpl: FetchLike, request: UploadRequest): Promise<StoredMessage> {
  const file = await prepareUploadFile(request.file, request.compressPhoto)
  // Reserve the final 4% for server-side verification & commit so the bar never sits at 100% while waiting.
  const transferCap = file.size > 0 ? Math.max(1, Math.floor(file.size * 0.96)) : 0
  const uploaded = await uploadChunks(fetchImpl, {
    ...request,
    file,
    compressPhoto: false,
    onProgress: (done, total) => {
      if (total <= 0) {
        request.onProgress(done, total)
        return
      }
      const scaled = Math.min(transferCap, Math.floor((done / total) * transferCap))
      request.onProgress(scaled, total)
    },
  })
  const auth = { Authorization: `Bearer ${request.token}` }
  abortIfNeeded(request.signal)
  const payload: Record<string, unknown> = {
    content: request.caption,
    reply_to: request.replyTo || null,
    is_sensitive: false,
    ...(request.topicId ? { topic_id: request.topicId } : {}),
    ...(uploaded.ossUploadId ? { oss_upload_id: uploaded.ossUploadId, parts: uploaded.parts ?? [] } : {}),
  }
  const completed = await fetchWithTimeout(
    fetchImpl,
    `/api/attachments/uploads/${encodeURIComponent(uploaded.uploadId)}/complete`,
    {
      method: 'POST',
      headers: { ...auth, 'Content-Type': 'application/json' },
      cache: 'no-store',
      body: JSON.stringify(payload),
    },
    COMPLETE_TIMEOUT_MS,
    request.signal,
  )
  if (!completed.ok) throw new UploadError(t('w.composer.abaa57'), completed.status)
  const stored = (await completed.json()) as StoredMessage
  request.onProgress(file.size, file.size)
  return stored
}

/**
 * Create (or resume) an upload session, preferring instant deduplication or direct-to-OSS
 * transfer (Single-PUT / Multipart) with real XHR progress and automatic chunk fallback.
 */
export async function uploadChunks(
  fetchImpl: FetchLike,
  request: Omit<UploadRequest, 'caption' | 'replyTo' | 'topicId'>,
): Promise<UploadedSession> {
  const { token, signal } = request
  const file = await prepareUploadFile(request.file, request.compressPhoto)
  const putImpl = resolvePutTransport(fetchImpl, request.put)
  const auth = { Authorization: `Bearer ${token}` }
  const init = (method: string, headers: Record<string, string>, body?: BodyInit): RequestInit => ({
    method,
    headers,
    cache: 'no-store',
    ...(body === undefined ? {} : { body }),
    ...(signal ? { signal } : {}),
  })

  const contentHash = await sha256HexOfSource(file, signal)
  abortIfNeeded(signal)

  const created = await fetchImpl(
    `/api/chats/${encodeURIComponent(request.chatId)}/attachments/uploads`,
    init(
      'POST',
      { ...auth, 'Content-Type': 'application/json' },
      JSON.stringify({
        file_name: file.name,
        mime_type: file.type || 'application/octet-stream',
        size_bytes: file.size,
        fingerprint: `${file.name}:${file.size}:${file.lastModified ?? 0}`,
        ...(contentHash ? { content_hash: contentHash } : {}),
      }),
    ),
  )
  if (!created.ok) throw new UploadError(CREATE_ERRORS[created.status] ?? t('w.composer.15ca5e'), created.status)
  const session = (await created.json()) as CreateUploadSessionResponse
  const uploadPath = `/api/attachments/uploads/${encodeURIComponent(session.upload_id)}`

  if (session.deduplicated) {
    request.onProgress(file.size, file.size)
    return { uploadId: session.upload_id }
  }

  const direct = session.direct_upload
  if (direct) {
    request.onProgress(0, file.size)
    if (direct.mode === 'multipart' && direct.multipart && direct.multipart.parts.length > 0) {
      const parts = await putDirectMultipart(putImpl, direct.multipart, file, request.onProgress, signal)
      if (parts) {
        return { uploadId: session.upload_id, ossUploadId: direct.multipart.oss_upload_id, parts }
      }
    } else if (direct.url) {
      const ok = await putDirectSingle(putImpl, direct, file, request.onProgress, signal)
      if (ok) return { uploadId: session.upload_id }
    }
  }

  // Resumable server chunked upload fallback (with live byte progress & stall watchdog per chunk).
  const chunkSize = request.chunkSize ?? UPLOAD_CHUNK_SIZE
  let offset = session.received_bytes
  request.onProgress(offset, file.size)
  while (offset < file.size) {
    abortIfNeeded(signal)
    const end = Math.min(offset + chunkSize, file.size)
    const chunk = file.slice(offset, end)
    const chunkLen = end - offset
    let result: { status: number; ok: boolean; bodyText: string } | null = null
    for (let attempt = 0; attempt <= MAX_RETRIES; attempt += 1) {
      abortIfNeeded(signal)
      try {
        result = await putImpl({
          url: `${uploadPath}/chunks?offset=${offset}`,
          method: 'PUT',
          headers: { ...auth, 'Content-Type': 'application/octet-stream' },
          body: chunk,
          totalBytes: chunkLen,
          onProgress: (loaded) => request.onProgress(Math.min(offset + loaded, file.size), file.size),
          ...(signal ? { signal } : {}),
        })
        if (result.ok || result.status === 409 || (result.status < 500 && result.status !== 429)) {
          break
        }
      } catch (error) {
        if ((error as { name?: string })?.name === 'AbortError') {
          void fetchImpl(uploadPath, { method: 'DELETE', headers: auth }).catch(() => undefined)
          throw error
        }
        if (attempt === MAX_RETRIES) throw error
      }
      await sleepWithAbort(300 * 2 ** attempt, signal)
    }
    if (!result) throw new UploadError(t('w.composer.907e62'), 0)
    const parsed = result.bodyText ? (JSON.parse(result.bodyText) as { received_bytes?: number }) : {}
    if (result.status === 409) {
      const received = parsed.received_bytes
      if (typeof received !== 'number' || received < 0 || received > file.size || received === offset) {
        throw new UploadError(t('w.composer.907e62'), 409)
      }
      offset = received
    } else if (!result.ok) {
      throw new UploadError(t('w.composer.907e62'), result.status)
    } else {
      offset = typeof parsed.received_bytes === 'number' ? parsed.received_bytes : end
    }
    request.onProgress(offset, file.size)
  }
  return { uploadId: session.upload_id }
}
