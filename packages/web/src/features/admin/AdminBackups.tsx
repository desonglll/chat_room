/**
 * System-administrator database backup status, OSS sync visibility, and manual trigger.
 */
import { useCallback, useEffect, useState } from 'react'
import type { AdminApi, BackupStatusResponse } from '@tg/core'
import { formatStorageBytes } from '@tg/core'
import { Button } from '@tg/ui'
import { t } from '../../i18n/index'

export function AdminBackups({ api }: { api: AdminApi }) {
  const [status, setStatus] = useState<BackupStatusResponse | null>(null)
  const [busy, setBusy] = useState(false)
  const [notice, setNotice] = useState('')
  const [error, setError] = useState('')

  const reload = useCallback(() => {
    if (typeof api.backups !== 'function') return
    api.backups().then(setStatus, () => setError(t('w.admin.failed')))
  }, [api])

  useEffect(() => {
    reload()
  }, [reload])

  const triggerBackup = () => {
    if (busy || typeof api.runBackup !== 'function') return
    setBusy(true)
    setError('')
    setNotice('')
    api
      .runBackup(false)
      .then(
        (run) => {
          setNotice(t('w.admin.backupSucceeded', formatStorageBytes(run.artifact_size_bytes ?? 0)))
          reload()
        },
        () => setError(t('w.admin.failed')),
      )
      .finally(() => setBusy(false))
  }

  return (
    <section className="tg-admin__card" aria-label={t('w.admin.backups')}>
      <div className="tg-admin__row">
        <h3 className="tg-admin__grow">{t('w.admin.backups')}</h3>
        <Button size="sm" variant="tonal" loading={busy} onClick={triggerBackup}>
          {busy ? t('w.admin.backupRunning') : t('w.admin.backupRunNow')}
        </Button>
      </div>
      {status ? (
        <>
          <p className="tg-admin__meta">
            {t(
              'w.admin.backupSchedule',
              status.enabled ? t('w.admin.backupOn') : t('w.admin.backupOff'),
              status.interval_minutes,
              status.target_backend,
              status.retention_count,
            )}
          </p>
          {status.oss_bucket ? (
            <p className="tg-admin__meta">
              {t('w.admin.backupOss', status.oss_bucket, status.oss_prefix ?? '/', status.oss_retention_count ?? 0)}
            </p>
          ) : null}
          {status.runs.length === 0 ? (
            <p className="tg-admin__meta">{t('w.admin.backupEmpty')}</p>
          ) : (
            <ul className="tg-admin__list">
              {status.runs.slice(0, 8).map((run) => (
                <li key={run.id} className="tg-admin__row">
                  <span className="tg-admin__grow">
                    <strong>{run.status}</strong> · {run.trigger} · {run.database_kind}
                    <span className="tg-admin__meta">
                      {' · '}
                      {new Date(run.started_at).toLocaleString()}
                      {run.artifact_size_bytes != null ? ` · ${formatStorageBytes(run.artifact_size_bytes)}` : ''}
                      {run.remote_uri ? ` · ${run.remote_uri}` : ''}
                    </span>
                  </span>
                </li>
              ))}
            </ul>
          )}
        </>
      ) : null}
      {notice ? <p role="status">{notice}</p> : null}
      {error ? <p role="alert">{error}</p> : null}
    </section>
  )
}
