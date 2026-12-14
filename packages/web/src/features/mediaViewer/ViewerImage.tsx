/**
 * TG-1302: the stage's photo. The original (`item.url`) is what the stage zooms and saves; while
 * it downloads, the bubble's thumbnail (`item.previewUrl`, already in the cache) fills the same
 * box underneath, so opening a photo shows it at once — sharpening, never blank. The original
 * stays transparent until it has loaded, then the preview layer goes away.
 */
import { useCallback, useEffect, useRef, useState, type Ref } from 'react'
import type { MediaItem } from './mediaItem'

function assignRef<T>(ref: Ref<T> | undefined, value: T | null) {
  if (!ref) return
  if (typeof ref === 'function') ref(value)
  else (ref as { current: T | null }).current = value
}

export function ViewerImage({ item, mediaRef }: { item: MediaItem; mediaRef?: Ref<HTMLImageElement> | undefined }) {
  const hasPreview = item.previewUrl !== item.url
  const [loadedUrl, setLoadedUrl] = useState<string | null>(null)
  const localRef = useRef<HTMLImageElement | null>(null)
  const loaded = !hasPreview || loadedUrl === item.url

  const bindRef = useCallback(
    (node: HTMLImageElement | null) => {
      localRef.current = node
      assignRef(mediaRef, node)
    },
    [mediaRef],
  )

  useEffect(() => {
    const img = localRef.current
    if (hasPreview && img && img.complete && img.naturalWidth > 0) {
      setLoadedUrl(item.url)
    }
  }, [hasPreview, item.url])

  return (
    <>
      {loaded ? null : (
        <img
          className="tg-mv__media tg-mv__media--preview"
          src={item.previewUrl}
          alt=""
          aria-hidden="true"
          draggable={false}
          decoding="async"
        />
      )}
      <img
        ref={bindRef}
        className="tg-mv__media"
        data-loading={loaded ? undefined : ''}
        src={item.url}
        alt={item.fileName}
        draggable={false}
        decoding="async"
        onLoad={() => setLoadedUrl(item.url)}
        // A failed original keeps the preview visible rather than an empty stage.
        onError={() => undefined}
      />
    </>
  )
}
