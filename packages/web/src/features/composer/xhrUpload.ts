/**
 * Browser XHR upload transport with real-time byte progress (`xhr.upload.onprogress`),
 * stall watchdog (aborts only when zero bytes advance for `stallTimeoutMs`, never while
 * actively transferring), and cooperative `AbortSignal` cancellation.
 *
 * Falls back cleanly to a `FetchLike` adapter in unit tests or non-browser hosts.
 */
import type { FetchLike } from '@tg/core'
import { resolveServerUrl } from '../../app/origin'

export interface PutRequest {
  url: string
  method?: string
  headers?: Record<string, string>
  body: Blob
  totalBytes: number
  onProgress?: (loadedBytes: number, totalBytes: number) => void
  signal?: AbortSignal
  stallTimeoutMs?: number
}

export interface PutResult {
  status: number
  ok: boolean
  etag: string
  bodyText: string
}

export type UploadPutFn = (request: PutRequest) => Promise<PutResult>

export const DEFAULT_STALL_TIMEOUT_MS = 20_000

function makeAbortError(): Error {
  const error = new Error('upload cancelled')
  error.name = 'AbortError'
  return error
}

export function xhrPut(request: PutRequest): Promise<PutResult> {
  if (request.signal?.aborted) return Promise.reject(makeAbortError())
  const stallMs = request.stallTimeoutMs ?? DEFAULT_STALL_TIMEOUT_MS

  return new Promise<PutResult>((resolve, reject) => {
    const xhr = new XMLHttpRequest()
    let settled = false
    let stallTimer: ReturnType<typeof setTimeout> | null = null
    let stalled = false

    const clearWatchdog = () => {
      if (stallTimer !== null) {
        clearTimeout(stallTimer)
        stallTimer = null
      }
    }

    const cleanup = () => {
      clearWatchdog()
      request.signal?.removeEventListener('abort', onAbort)
    }

    const finish = (fn: () => void) => {
      if (settled) return
      settled = true
      cleanup()
      fn()
    }

    const resetWatchdog = () => {
      clearWatchdog()
      if (stallMs <= 0) return
      stallTimer = setTimeout(() => {
        stalled = true
        xhr.abort()
        finish(() => reject(new Error('upload stalled')))
      }, stallMs)
    }

    const onAbort = () => {
      xhr.abort()
      finish(() => reject(makeAbortError()))
    }

    request.signal?.addEventListener('abort', onAbort, { once: true })

    xhr.open(request.method || 'PUT', resolveServerUrl(request.url), true)
    for (const [key, value] of Object.entries(request.headers ?? {})) {
      if (key.toLowerCase() !== 'content-length') {
        xhr.setRequestHeader(key, value)
      }
    }

    xhr.upload.onprogress = (event) => {
      resetWatchdog()
      const total = event.lengthComputable && event.total > 0 ? event.total : request.totalBytes
      const loaded = Math.min(event.loaded, total)
      request.onProgress?.(loaded, total)
    }

    xhr.onload = () => {
      finish(() => {
        const status = xhr.status
        const ok = status >= 200 && status < 300
        if (ok) request.onProgress?.(request.totalBytes, request.totalBytes)
        resolve({
          status,
          ok,
          etag: xhr.getResponseHeader('etag') ?? xhr.getResponseHeader('ETag') ?? '',
          bodyText: typeof xhr.responseText === 'string' ? xhr.responseText : '',
        })
      })
    }

    xhr.onerror = () => {
      finish(() => reject(new Error('network error during upload')))
    }

    xhr.onabort = () => {
      if (stalled) return
      finish(() => reject(makeAbortError()))
    }

    resetWatchdog()
    xhr.send(request.body)
  })
}

export function fetchPut(fetchImpl: FetchLike): UploadPutFn {
  return async (request) => {
    const headers: Record<string, string> = {}
    for (const [key, value] of Object.entries(request.headers ?? {})) {
      if (key.toLowerCase() !== 'content-length') headers[key] = value
    }
    const response = await fetchImpl(request.url, {
      method: request.method || 'PUT',
      headers,
      body: request.body,
      ...(request.signal ? { signal: request.signal } : {}),
    })
    const bodyText = await response.text().catch(() => '')
    if (response.ok) request.onProgress?.(request.totalBytes, request.totalBytes)
    return {
      status: response.status,
      ok: response.ok,
      etag: response.headers.get('etag') ?? response.headers.get('ETag') ?? '',
      bodyText,
    }
  }
}
