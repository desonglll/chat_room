/** Native tactile haptics on iOS/Android; silent no-op in web browsers. */
import { getNativePlugin } from './detect'
import type { CapacitorHapticsPlugin } from './types'

const haptics = () => getNativePlugin<CapacitorHapticsPlugin>('Haptics')

export function hapticImpact(style: 'LIGHT' | 'MEDIUM' | 'HEAVY' = 'LIGHT'): void {
  void haptics()
    ?.impact({ style })
    .catch(() => undefined)
}

export function hapticNotification(type: 'SUCCESS' | 'WARNING' | 'ERROR' = 'SUCCESS'): void {
  void haptics()
    ?.notification({ type })
    .catch(() => undefined)
}

export function hapticSelection(): void {
  void haptics()
    ?.selectionChanged()
    .catch(() => undefined)
}
