/**
 * Settings → 我的账号 (TG-110): name, bio and link, saved through the existing
 * `PATCH /api/users/me`. The username is shown read-only (there is no rename endpoint). The
 * saved `User` goes back into `authStore`, so the settings header and every other reader of
 * the session follow at once. TG-511 adds the avatar page beside this one.
 */
import { useEffect, useState, type FormEvent } from 'react'
import { ApiError, authStore, checkUsername, selectToken, updateCurrentUser, updateUsername } from '@tg/core'
import { Button, TextField } from '@tg/ui'
import { useStore } from 'zustand/react'
import { apiClient } from '../../../../app/client'
import { browserStorage } from '../../../../app/platform'
import { persistUpdatedUser } from '../../../../app/session'
import { showToast } from '../../../../app/toast'
import type { SettingsPageProps } from '../settingsRegistry'
import {
  PROFILE_LIMITS,
  profileDraftFrom,
  profilePatch,
  validateProfileDraft,
  type ProfileDraft,
} from '../profileModel'
import { t } from '../../../../i18n/index'

const REASON_COPY: Record<string, () => string> = {
  too_short: () => t('w.username.tooShort'),
  too_long: () => t('w.username.tooLong'),
  invalid_chars: () => t('w.username.invalidChars'),
  reserved: () => t('w.username.reserved'),
  taken: () => t('w.username.taken'),
}

export function AccountPage({ onBack }: SettingsPageProps) {
  const token = useStore(authStore, selectToken)
  const user = useStore(authStore, (state) => state.session?.user ?? null)
  const [draft, setDraft] = useState<ProfileDraft | null>(user ? profileDraftFrom(user) : null)
  const [emojiAvatar, setEmojiAvatar] = useState(
    user && !user.avatar_emoji.startsWith('/api/') ? user.avatar_emoji : '',
  )
  const [usernameInput, setUsernameInput] = useState(user?.username ?? '')
  const [usernameStatus, setUsernameStatus] = useState<{
    checking: boolean
    available: boolean | null
    error: string
  }>({ checking: false, available: null, error: '' })
  const [savingUsername, setSavingUsername] = useState(false)
  const [saving, setSaving] = useState(false)
  const [failure, setFailure] = useState('')

  useEffect(() => {
    if (!user) return
    setDraft((prev) => prev ?? profileDraftFrom(user))
    setUsernameInput((prev) => prev || user.username)
  }, [user])

  const trimmedUsername = usernameInput.trim().replace(/^@+/, '')
  const usernameChanged = Boolean(user && trimmedUsername && trimmedUsername !== user.username)

  useEffect(() => {
    if (!user || !usernameChanged) {
      setUsernameStatus({ checking: false, available: null, error: '' })
      return
    }
    let cancelled = false
    setUsernameStatus({ checking: true, available: null, error: '' })
    const timer = globalThis.setTimeout(() => {
      void checkUsername(apiClient, trimmedUsername, token)
        .then((res) => {
          if (cancelled) return
          if (res.available) {
            setUsernameStatus({ checking: false, available: true, error: '' })
          } else {
            const msg = (res.reason && REASON_COPY[res.reason]?.()) || t('w.username.taken')
            setUsernameStatus({ checking: false, available: false, error: msg })
          }
        })
        .catch(() => {
          if (!cancelled) setUsernameStatus({ checking: false, available: null, error: '' })
        })
    }, 280)
    return () => {
      cancelled = true
      globalThis.clearTimeout(timer)
    }
  }, [user, usernameChanged, trimmedUsername, token])

  if (!user || !draft) return null

  const errors = validateProfileDraft(draft)
  const currentEmoji = user.avatar_emoji.startsWith('/api/') ? '' : user.avatar_emoji
  const emojiChanged = emojiAvatar.trim() !== currentEmoji
  const basePatch = profilePatch(user, draft)
  const patch =
    basePatch || emojiChanged
      ? { ...(basePatch ?? {}), ...(emojiChanged ? { avatar_emoji: emojiAvatar.trim() } : {}) }
      : null
  const invalid = Object.keys(errors).length > 0

  const submitProfile = async (event: FormEvent) => {
    event.preventDefault()
    if (!patch || invalid || saving) return
    setSaving(true)
    setFailure('')
    try {
      const saved = await updateCurrentUser(apiClient, token, patch)
      persistUpdatedUser(browserStorage, authStore, saved)
      setDraft(profileDraftFrom(saved))
      setEmojiAvatar(saved.avatar_emoji.startsWith('/api/') ? '' : saved.avatar_emoji)
      showToast(t('w.settings.fadf24'), 'success')
      onBack()
    } catch {
      setFailure(t('w.settings.f6d210'))
    } finally {
      setSaving(false)
    }
  }

  const submitUsername = async () => {
    if (!usernameChanged || savingUsername || usernameStatus.checking || usernameStatus.available === false) return
    setSavingUsername(true)
    try {
      const saved = await updateUsername(apiClient, token, trimmedUsername)
      persistUpdatedUser(browserStorage, authStore, saved)
      setUsernameInput(saved.username)
      setUsernameStatus({ checking: false, available: null, error: '' })
      showToast(t('w.username.saved'), 'success')
    } catch (error) {
      const msg = error instanceof ApiError && error.status === 409 ? t('w.username.taken') : t('w.username.failed')
      setUsernameStatus({ checking: false, available: false, error: msg })
      showToast(msg, 'error')
    } finally {
      setSavingUsername(false)
    }
  }

  const field = (key: keyof ProfileDraft) => (value: string) => setDraft({ ...draft, [key]: value })

  return (
    <div className="tg-settings-account">
      <div className="tg-settings__group">
        <TextField
          label={t('w.username.label')}
          value={usernameInput}
          maxLength={32}
          startAdornment="@"
          hint={
            usernameStatus.checking
              ? t('w.username.checking')
              : usernameStatus.available
                ? t('w.username.available')
                : t('w.username.hint')
          }
          error={usernameStatus.error || undefined}
          fullWidth
          onChange={(event) => setUsernameInput(event.target.value.replace(/^@+/, ''))}
        />
        <div className="tg-settings__actions">
          <Button
            type="button"
            variant="tonal"
            disabled={!usernameChanged || usernameStatus.checking || usernameStatus.available === false}
            loading={savingUsername}
            onClick={() => void submitUsername()}
            fullWidth
          >
            {savingUsername ? t('w.username.saving') : t('w.username.save')}
          </Button>
        </div>
      </div>
      <form className="tg-settings-account" onSubmit={(event) => void submitProfile(event)} noValidate>
        <div className="tg-settings__group">
          <TextField
            label={t('w.settings.1be7ae')}
            value={draft.displayName}
            maxLength={PROFILE_LIMITS.displayName}
            error={errors.displayName}
            fullWidth
            onChange={(event) => field('displayName')(event.target.value)}
          />
          <TextField
            label={t('w.settings.5ea2e0')}
            value={draft.signature}
            maxLength={PROFILE_LIMITS.signature}
            hint={t('w.settings.2e2912')}
            error={errors.signature}
            fullWidth
            onChange={(event) => field('signature')(event.target.value)}
          />
          <TextField
            label={t('w.settings.715022')}
            type="url"
            value={draft.homepage}
            maxLength={PROFILE_LIMITS.homepage}
            error={errors.homepage}
            fullWidth
            onChange={(event) => field('homepage')(event.target.value)}
          />
          <TextField
            label={t('w.username.emojiLabel')}
            value={emojiAvatar}
            maxLength={8}
            hint={t('w.username.emojiHint')}
            fullWidth
            onChange={(event) => setEmojiAvatar(event.target.value)}
          />
        </div>
        {failure ? (
          <p className="tg-settings__error" role="alert">
            {failure}
          </p>
        ) : null}
        <div className="tg-settings__actions">
          <Button type="submit" disabled={!patch || invalid} loading={saving} fullWidth>
            {t('w.settings.fadf24')}
          </Button>
        </div>
      </form>
    </div>
  )
}

export default AccountPage
