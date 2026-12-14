/** Copies a set's share link; resolves false when the clipboard is unavailable. */
import { publicOrigin } from '../../../app/origin'
import { copyText } from '../../../app/platform'
import { stickerSetLink } from './setOrder'

export async function copyStickerSetLink(shortName: string): Promise<boolean> {
  return copyText(stickerSetLink(publicOrigin(), shortName))
}
