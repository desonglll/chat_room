/**
 * TG-601 / OP-203: browser & lock-screen notification settings card.
 * Supports:
 * - Web Push toggle (with iOS Add-to-Home-Screen guidance, HTTPS check, permission status)
 * - Foreground / background-tab browser alert toggle
 * - 3-tier notification detail level (`full` / `sender_only` / `minimal`), always editable
 * - One-click test notification (verifies both server Web Push and browser alert)
 */
import { useEffect, useState } from 'react'
import type { NotificationDetailLevel } from '@tg/core'
import { settingsStore } from '@tg/core'
import { Button, Toggle } from '@tg/ui'
import { useStore } from 'zustand/react'
import { isNativeApp } from '../../app/native/detect'
import { browserStorage } from '../../app/platform'
import { showToast } from '../../app/toast'
import { t } from '../../i18n/index'
import { sendLocalTestNotification } from '../notifications/browserNotify'
import type { PushState } from './webPush'
import { disablePush, enablePush, pushStatus, sendServerTestPush, updatePushDetailLevel } from './webPush'

const NOTE: Partial<Record<PushState, string>> = {
  ios_needs_pwa: 'w.push.iosNeedsPwa',
  insecure: 'w.push.insecureContext',
  unsupported: 'w.pwa.pushUnsupported',
  unavailable: 'w.pwa.pushUnavailable',
  denied: 'w.pwa.pushDenied',
}

export function PushToggle({ initial }: { initial?: PushState }) {
  const detailLevel = useStore(settingsStore, (s) => s.notificationDetailLevel)
  const browserAlertsOn = useStore(settingsStore, (s) => s.notificationsEnabled)
  const [state, setState] = useState<PushState | null>(initial ?? null)
  const [busy, setBusy] = useState(false)
  const [testing, setTesting] = useState(false)

  useEffect(() => {
    if (initial !== undefined) return
    let alive = true
    void pushStatus().then(
      (snap) => alive && setState(snap.state),
      () => alive && setState('unsupported'),
    )
    return () => {
      alive = false
    }
  }, [initial])

  if (state === null) return null
  const note = NOTE[state]

  const togglePush = (on: boolean) => {
    setBusy(true)
    void (on ? enablePush(detailLevel) : disablePush())
      .then(
        (next) => {
          setState(next)
          if (next === 'on') showToast(t('w.push.enabledToast'), 'success')
          else if (next === 'denied') showToast(t('w.pwa.pushDenied'), 'error')
        },
        () => {
          showToast(t('w.push.subscribeFailed'), 'error')
        },
      )
      .finally(() => setBusy(false))
  }

  const toggleBrowserAlerts = (on: boolean) => {
    settingsStore.getState().update({ notificationsEnabled: on })
    settingsStore.getState().persist(browserStorage)
    if (!on) return
    if (isNativeApp()) {
      void import('../../app/native/nativePush').then((mod) => mod.requestNativeLocalNotificationPermission())
      return
    }
    if (typeof Notification !== 'undefined' && Notification.permission === 'default') {
      void Notification.requestPermission()
    }
  }

  const changeDetailLevel = (next: NotificationDetailLevel) => {
    void updatePushDetailLevel(next).then(() => showToast(t('w.push.detailSaved'), 'success'))
  }

  const runTest = async () => {
    if (testing) return
    setTesting(true)
    try {
      let ok = false
      if (state === 'on') {
        const res = await sendServerTestPush()
        if (res && res.sent > 0) ok = true
      }
      const localOk = await sendLocalTestNotification(detailLevel)
      if (ok || localOk) showToast(t('w.push.testSent'), 'success')
      else showToast(t('w.push.testFailed'), 'error')
    } finally {
      setTesting(false)
    }
  }

  return (
    <section className="tg-notify-settings__card" aria-label={t('w.pwa.push')}>
      <h3 className="tg-notify-settings__title">{t('w.pwa.push')}</h3>
      <Toggle
        label={t('w.pwa.push')}
        description={note ? t(note) : t('w.pwa.pushDescription')}
        checked={state === 'on'}
        disabled={busy || note !== undefined}
        onCheckedChange={togglePush}
      />
      {state === 'ios_needs_pwa' ? (
        <p className="tg-notify-settings__hint" role="note">
          {t('w.push.iosSteps')}
        </p>
      ) : null}
      <Toggle
        label={t('w.push.browserAlerts')}
        description={t('w.push.browserAlertsDesc')}
        checked={browserAlertsOn}
        onCheckedChange={toggleBrowserAlerts}
      />
      <label className="tg-notify-settings__sound">
        <span>{t('w.push.detailLevelLabel')}</span>
        <select
          aria-label={t('w.push.detailLevelLabel')}
          value={detailLevel}
          onChange={(event) => changeDetailLevel(event.target.value as NotificationDetailLevel)}
        >
          <option value="full">{t('w.push.detailFull')}</option>
          <option value="sender_only">{t('w.push.detailSenderOnly')}</option>
          <option value="minimal">{t('w.push.detailMinimal')}</option>
        </select>
      </label>
      <p className="tg-notify-settings__hint">
        {detailLevel === 'full'
          ? t('w.push.detailFullHint')
          : detailLevel === 'sender_only'
            ? t('w.push.detailSenderOnlyHint')
            : t('w.push.detailMinimalHint')}
      </p>
      <div>
        <Button variant="tonal" size="sm" loading={testing} onClick={() => void runTest()}>
          {t('w.push.testBtn')}
        </Button>
      </div>
    </section>
  )
}
