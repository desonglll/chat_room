import type { ReactNode } from 'react'
import { renderFormattedText } from './formatText'

/**
 * A padded text block ending in the meta spacer. Every built-in content that ends in text
 * (plain text, captions, the file card's size line, the deleted placeholder) goes through
 * here, so the no-overlap rule has exactly one implementation.
 */
export function MessageText({
  text,
  metaSpacer,
  className,
}: {
  text: string
  metaSpacer: ReactNode
  className?: string | undefined
}) {
  return (
    <div className={className === undefined ? 'tg-bubble__text' : `tg-bubble__text ${className}`} dir="auto">
      {renderFormattedText(text)}
      {metaSpacer}
    </div>
  )
}
