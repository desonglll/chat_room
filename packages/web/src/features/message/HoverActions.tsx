/**
 * The pointer-only action bar beside a bubble: react, reply, more. Hidden until the row is
 * hovered or holds focus (CSS), and never shown on touch-only devices, where the long-press
 * context menu is the route. Every button is also reachable from the context menu, so the
 * bar is a shortcut and never the only way to an action.
 */
import { useRef, useState } from 'react'
import { IconButton, Menu, Popover, type MenuItem } from '@tg/ui'
import { QUICK_REACTIONS } from '@tg/core'
import { MoreGlyph, ReplyGlyph, SmileGlyph } from './icons'
import { t } from '../../i18n/index'

const EXTRA_REACTIONS = ['🔥', '🎉', '😍', '🤔', '🙏', '💯', '🚀', '👀', '🤝', '🥳'] as const

export function HoverActions({
  items,
  onReply,
  onReact,
  chosenReactions,
}: {
  items: readonly MenuItem[]
  onReply?: (() => void) | undefined
  onReact?: ((emoji: string) => void) | undefined
  chosenReactions?: ReadonlySet<string> | undefined
}) {
  const reactRef = useRef<HTMLButtonElement>(null)
  const moreRef = useRef<HTMLButtonElement>(null)
  const [picker, setPicker] = useState(false)
  const [expanded, setExpanded] = useState(false)
  const [more, setMore] = useState(false)

  if (onReact === undefined && onReply === undefined && items.length === 0) return null

  const closePicker = () => {
    setPicker(false)
    setExpanded(false)
  }

  return (
    <div className="tg-bubble__actions" data-open={picker || more ? '' : undefined}>
      {onReact === undefined ? null : (
        <>
          <IconButton
            ref={reactRef}
            label={t('w.message.f98e94')}
            size="sm"
            onClick={() =>
              setPicker((open) => {
                if (open) setExpanded(false)
                return !open
              })
            }
          >
            <SmileGlyph />
          </IconButton>
          <Popover
            open={picker}
            onClose={closePicker}
            anchor={reactRef}
            placement="top"
            surface="menu"
            focus="move"
            aria-label={t('w.message.483ee7')}
            insideRefs={[reactRef]}
          >
            <div
              className="tg-bubble__reaction-picker"
              data-expanded={expanded || undefined}
              role="group"
              aria-label={t('w.message.57e26d')}
            >
              {(expanded ? [...QUICK_REACTIONS, ...EXTRA_REACTIONS] : QUICK_REACTIONS).map((emoji) => (
                <button
                  key={emoji}
                  type="button"
                  className="tg-bubble__reaction-pick"
                  aria-pressed={chosenReactions?.has(emoji) || undefined}
                  aria-label={t('w.message.0929b9', emoji)}
                  onClick={() => {
                    closePicker()
                    onReact(emoji)
                  }}
                >
                  {emoji}
                </button>
              ))}
              {!expanded ? (
                <button
                  type="button"
                  className="tg-bubble__reaction-pick tg-bubble__reaction-more"
                  aria-label={t('w.ux.moreReactions')}
                  title={t('w.ux.moreReactions')}
                  onClick={() => setExpanded(true)}
                >
                  +
                </button>
              ) : null}
            </div>
          </Popover>
        </>
      )}
      {onReply === undefined ? null : (
        <IconButton label={t('w.message.ffc785')} size="sm" onClick={onReply}>
          <ReplyGlyph />
        </IconButton>
      )}
      {items.length === 0 ? null : (
        <>
          <IconButton ref={moreRef} label={t('w.message.77836d')} size="sm" onClick={() => setMore((open) => !open)}>
            <MoreGlyph />
          </IconButton>
          <Menu
            open={more}
            onClose={() => setMore(false)}
            anchor={moreRef}
            items={items}
            placement="bottom-end"
            aria-label={t('w.message.9f2251')}
            triggerRef={moreRef}
          />
        </>
      )}
    </div>
  )
}
