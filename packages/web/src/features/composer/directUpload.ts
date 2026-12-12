/**
 * Aliyun OSS V4 presigned direct upload helpers (Single-PUT & concurrent Multipart)
 * built on top of `UploadPutFn` (real-time `XMLHttpRequest.upload.onprogress` in browsers).
 */
import type { UploadPutFn } from './xhrUpload'

export interface UploadSource {
  name: string
  size: number
  type: string
  lastModified?: number
  slice(start: number, end: number): Blob
}

export interface MultipartPartTarget {
  part_number: number
  offset: number
  size_bytes: number
  url: string
}

export interface DirectUploadTarget {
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

export interface CompletedUploadPart {
  part_number: number
  etag: string
}

export const MAX_RETRIES = 2
const MULTIPART_CONCURRENCY = 3

export function abortIfNeeded(signal?: AbortSignal): void {
  if (signal?.aborted) {
    const error = new Error('upload cancelled')
    error.name = 'AbortError'
    throw error
  }
}

export async function sleepWithAbort(ms: number, signal?: AbortSignal): Promise<void> {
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

function wholeBody(file: UploadSource): Blob {
  return file instanceof Blob ? file : file.slice(0, file.size)
}

export async function putDirectSingle(
  putImpl: UploadPutFn,
  target: DirectUploadTarget,
  file: UploadSource,
  onProgress: (done: number, total: number) => void,
  signal?: AbortSignal,
): Promise<boolean> {
  const headers: Record<string, string> = {}
  for (const [key, value] of Object.entries(target.headers ?? {})) {
    if (key.toLowerCase() !== 'content-length') headers[key] = value
  }
  const body = wholeBody(file)
  for (let attempt = 0; attempt <= MAX_RETRIES; attempt += 1) {
    abortIfNeeded(signal)
    try {
      const response = await putImpl({
        url: target.url,
        method: target.method || 'PUT',
        headers,
        body,
        totalBytes: file.size,
        onProgress: (loaded) => onProgress(Math.min(loaded, file.size), file.size),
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
    await sleepWithAbort(300 * 2 ** attempt, signal)
  }
  return false
}

export async function putDirectMultipart(
  putImpl: UploadPutFn,
  multipart: NonNullable<DirectUploadTarget['multipart']>,
  file: UploadSource,
  onProgress: (done: number, total: number) => void,
  signal?: AbortSignal,
): Promise<CompletedUploadPart[] | null> {
  const parts = multipart.parts
  const completed: CompletedUploadPart[] = []
  const partLoaded = new Map<number, number>()
  let nextIndex = 0

  const emitAggregate = () => {
    let total = 0
    for (const bytes of partLoaded.values()) total += bytes
    onProgress(Math.min(total, file.size), file.size)
  }

  const uploadOne = async (part: MultipartPartTarget): Promise<CompletedUploadPart | null> => {
    const chunk = file.slice(part.offset, part.offset + part.size_bytes)
    for (let attempt = 0; attempt <= MAX_RETRIES; attempt += 1) {
      abortIfNeeded(signal)
      partLoaded.set(part.part_number, 0)
      emitAggregate()
      try {
        const resp = await putImpl({
          url: part.url,
          method: 'PUT',
          body: chunk,
          totalBytes: part.size_bytes,
          onProgress: (loaded) => {
            partLoaded.set(part.part_number, Math.min(loaded, part.size_bytes))
            emitAggregate()
          },
          ...(signal ? { signal } : {}),
        })
        if (resp.ok) {
          if (!resp.etag) return null
          partLoaded.set(part.part_number, part.size_bytes)
          emitAggregate()
          return { part_number: part.part_number, etag: resp.etag }
        }
        if (resp.status < 500 && resp.status !== 429) return null
      } catch (error) {
        if ((error as { name?: string })?.name === 'AbortError') throw error
        if (attempt === MAX_RETRIES) return null
      }
      await sleepWithAbort(300 * 2 ** attempt, signal)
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
