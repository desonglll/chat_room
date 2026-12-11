/**
 * Attachment upload client supporting:
 * 1. Instant deduplication (same-user SHA-256 hit -> zero bytes uploaded)
 * 2. Aliyun OSS V4 presigned Single-PUT direct upload (zero Rust ingress/egress)
 * 3. Aliyun OSS V4 presigned Multipart concurrent direct upload for large files
 * 4. Automatic fallback to resumable server chunked upload with per-chunk retry
 * 5. Cooperative cancellation (`AbortSignal`) and session cleanup
 */
import type { FetchLike, StoredMessage } from '@tg/core'
import { UPLOAD_CHUNK_SIZE } from '@tg/core'
import { t } from '../../i18n/index'
import { sha256HexOfSource } from './hashBlob'

export interface UploadSource {
  name: string
  size: number
  type: string
  lastModified?: number
  slice(start: number, end: number): Blob
}

export interface UploadRequest {
  chatId: string
  token: string
  file: UploadSource
  caption: string
  replyTo: string | null
  topicId?: string | null | undefined
  onProgress(uploadedBytes: number, totalBytes: number): void
  signal?: AbortSignal
  chunkSize?: number
}

interface MultipartPartTarget {
  part_number: number
  offset: number
  size_bytes: number
  url: string
}

interface DirectUploadTarget {
  mode?: 'single_put' | 'multipart'
  method: string
  url: string
  headers?: Record<string, string>
  multipart?: {
    oss_upload_id: string
    part_size_bytes: number
    parts: MultipartPartTarget[]
  }
}

interface CreateUploadSessionResponse {
  upload_id: string
  received_bytes: number
  deduplicated?: boolean
  direct_upload?: DirectUploadTarget | null
}

interface CompletedUploadPart {
  part_number: number
  etag: string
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

const MAX_RETRIES = 2
const MULTIPART_CONCURRENCY = 3

function abortIfNeeded(signal?: AbortSignal): void {
  if (signal?.aborted) {
    const error = new Error('upload cancelled')
    error.name = 'AbortError'
    throw error
  }
}

async function sleep(ms: number, signal?: AbortSignal): Promise<void> {
  if (ms <= 0) return
  await new Promise<void>((resolve, reject) => {
    const timer = setTimeout(() => {
      signal?.removeEventListener('abort', onAbort)
      resolve()
    }, ms)
    const onAbort = () => {
      clearTimeout(timer)
      const error = new Error('upload cancelled')
      error.name = 'AbortError'
      reject(error)
    }
    signal?.addEventListener('abort', onAbort, { once: true })
  })
}

async function putDirectSingle(
  fetchImpl: FetchLike,
  target: DirectUploadTarget,
  file: UploadSource,
  onProgress: (done: number, total: number) => void,
  signal?: AbortSignal,
): Promise<boolean> {
  const headers: Record<string, string> = {}
  for (const [key, value] of Object.entries(target.headers ?? {})) {
    if (key.toLowerCase() !== 'content-length') headers[key] = value
  }
  const body = file.slice(0, file.size)
  for (let attempt = 0; attempt <= MAX_RETRIES; attempt += 1) {
    abortIfNeeded(signal)
    try {
      const response = await fetchImpl(target.url, {
        method: target.method || 'PUT',
        headers,
        body,
        ...(signal ? { signal } : {}),
      })
      if (response.ok) {
        onProgress(file.size, file.size)
        return true
      }
      if (response.status < 500 && response.status !== 429) return false
    } catch (error) {
      if ((error as { name?: string })?.name === 'AbortError') throw error
      if (attempt === MAX_RETRIES) return false
    }
    await sleep(300 * 2 ** attempt, signal)
  }
  return false
}

async function putDirectMultipart(
  fetchImpl: FetchLike,
  multipart: NonNullable<DirectUploadTarget['multipart']>,
  file: UploadSource,
  onProgress: (done: number, total: number) => void,
  signal?: AbortSignal,
): Promise<CompletedUploadPart[] | null> {
  const parts = multipart.parts
  const completed: CompletedUploadPart[] = []
  let nextIndex = 0
  let uploadedBytes = 0

  const uploadOne = async (part: MultipartPartTarget): Promise<CompletedUploadPart | null> => {
    const chunk = file.slice(part.offset, part.offset + part.size_bytes)
    for (let attempt = 0; attempt <= MAX_RETRIES; attempt += 1) {
      abortIfNeeded(signal)
      try {
        const resp = await fetchImpl(part.url, {
          method: 'PUT',
          body: chunk,
          ...(signal ? { signal } : {}),
        })
        if (resp.ok) {
          const etag = resp.headers.get('etag') ?? resp.headers.get('ETag') ?? ''
          if (!etag) return null
          uploadedBytes += part.size_bytes
          onProgress(Math.min(uploadedBytes, file.size), file.size)
          return { part_number: part.part_number, etag }
        }
        if (resp.status < 500 && resp.status !== 429) return null
      } catch (error) {
        if ((error as { name?: string })?.name === 'AbortError') throw error
        if (attempt === MAX_RETRIES) return null
      }
      await sleep(300 * 2 ** attempt, signal)
    }
    return null
  }

  let failed = false
  const workers = Array.from({ length: Math.min(MULTIPART_CONCURRENCY, parts.length) }, async () => {
    while (!failed && nextIndex < parts.length) {
      const part = parts[nextIndex++]!
      const result = await uploadOne(part)
      if (!result) {
        failed = true
        return
      }
      completed.push(result)
    }
  })
  await Promise.all(workers)
  if (failed || completed.length !== parts.length) return null
  completed.sort((a, b) => a.part_number - b.part_number)
  return completed
}

export async function uploadAttachment(fetchImpl: FetchLike, request: UploadRequest): Promise<StoredMessage> {
  const uploaded = await uploadChunks(fetchImpl, request)
  const auth = { Authorization: `Bearer ${request.token}` }
  abortIfNeeded(request.signal)
  const payload: Record<string, unknown> = {
    content: request.caption,
    reply_to: request.replyTo || null,
    is_sensitive: false,
    ...(request.topicId ? { topic_id: request.topicId } : {}),
    ...(uploaded.ossUploadId ? { oss_upload_id: uploaded.ossUploadId, parts: uploaded.parts ?? [] } : {}),
  }
  const completed = await fetchImpl(`/api/attachments/uploads/${encodeURIComponent(uploaded.uploadId)}/complete`, {
    method: 'POST',
    headers: { ...auth, 'Content-Type': 'application/json' },
    cache: 'no-store',
    body: JSON.stringify(payload),
    ...(request.signal ? { signal: request.signal } : {}),
  })
  if (!completed.ok) throw new UploadError(t('w.composer.abaa57'), completed.status)
  return (await completed.json()) as StoredMessage
}

/**
 * Create (or resume) an upload session, preferring instant deduplication or direct-to-OSS
 * transfer (Single-PUT / Multipart) and falling back seamlessly to resumable server chunks.
 */
export async function uploadChunks(
  fetchImpl: FetchLike,
  request: Omit<UploadRequest, 'caption' | 'replyTo' | 'topicId'>,
): Promise<UploadedSession> {
  const { file, token, signal } = request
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
      const parts = await putDirectMultipart(fetchImpl, direct.multipart, file, request.onProgress, signal)
      if (parts) {
        return { uploadId: session.upload_id, ossUploadId: direct.multipart.oss_upload_id, parts }
      }
    } else if (direct.url) {
      const ok = await putDirectSingle(fetchImpl, direct, file, request.onProgress, signal)
      if (ok) return { uploadId: session.upload_id }
    }
  }

  // Resumable server chunked upload fallback (with per-chunk transient retry).
  const chunkSize = request.chunkSize ?? UPLOAD_CHUNK_SIZE
  let offset = session.received_bytes
  request.onProgress(offset, file.size)
  while (offset < file.size) {
    abortIfNeeded(signal)
    const chunk = file.slice(offset, Math.min(offset + chunkSize, file.size))
    let response: Response | null = null
    for (let attempt = 0; attempt <= MAX_RETRIES; attempt += 1) {
      abortIfNeeded(signal)
      try {
        response = await fetchImpl(
          `${uploadPath}/chunks?offset=${offset}`,
          init('PUT', { ...auth, 'Content-Type': 'application/octet-stream' }, chunk),
        )
        if (response.ok || response.status === 409 || (response.status < 500 && response.status !== 429)) {
          break
        }
      } catch (error) {
        if ((error as { name?: string })?.name === 'AbortError') {
          void fetchImpl(uploadPath, { method: 'DELETE', headers: auth }).catch(() => undefined)
          throw error
        }
        if (attempt === MAX_RETRIES) throw error
      }
      await sleep(300 * 2 ** attempt, signal)
    }
    if (!response) throw new UploadError(t('w.composer.907e62'), 0)
    if (response.status === 409) {
      const body = (await response.json()) as { received_bytes?: number }
      const received = body.received_bytes
      if (typeof received !== 'number' || received < 0 || received > file.size || received === offset) {
        throw new UploadError(t('w.composer.907e62'), 409)
      }
      offset = received
    } else if (!response.ok) {
      throw new UploadError(t('w.composer.907e62'), response.status)
    } else {
      offset = ((await response.json()) as { received_bytes: number }).received_bytes
    }
    request.onProgress(offset, file.size)
  }
  return { uploadId: session.upload_id }
}
