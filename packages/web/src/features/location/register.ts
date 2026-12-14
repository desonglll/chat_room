/** TG-407 side-effect module, imported once by `main.tsx`: lazy-loaded location bubbles. */
import { createElement, lazy, Suspense } from 'react'
import { registerMessageContent, type MessageContentProps } from '../message'

const LazyLocationContent = lazy(() => import('./LocationContent').then((m) => ({ default: m.LocationContent })))

function DeferredLocationContent(props: MessageContentProps) {
  return createElement(Suspense, { fallback: null }, createElement(LazyLocationContent, props))
}

registerMessageContent('location', DeferredLocationContent, {
  match: (message) => message.location !== undefined && message.recalled_at === null,
  priority: 30,
})
