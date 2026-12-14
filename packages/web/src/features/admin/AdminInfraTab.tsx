import { useEffect, useState } from 'react'
import { App, Button, Card, Col, Descriptions, Popconfirm, Row, Space, Table, Tag, Typography } from 'antd'
import { CloudUploadOutlined, DeleteOutlined, DownloadOutlined, ReloadOutlined, SyncOutlined } from '@ant-design/icons'
import type { AdminApi, AdminOverview, BackupStatusResponse } from '@tg/core'
import { authStore, selectToken } from '@tg/core'
import { browserFetch } from '../../app/platform'
import { adminExtendedApi, formatBytes, type PlatformTelemetry } from './adminExtendedApi'

const { Text } = Typography

interface Props {
  api: AdminApi
  overview: AdminOverview
  telemetry: PlatformTelemetry | null
  onRefresh: () => void
}

export function AdminInfraTab({ api, overview, telemetry, onRefresh }: Props) {
  const { message } = App.useApp()
  const [backups, setBackups] = useState<BackupStatusResponse | null>(null)
  const [busy, setBusy] = useState<string | null>(null)

  const loadBackups = async () => {
    try {
      setBackups(await api.backups())
    } catch {
      /* optional */
    }
  }

  useEffect(() => {
    void loadBackups()
  }, [])

  const runAction = async (key: string, fn: () => Promise<void>, okText: string) => {
    setBusy(key)
    try {
      await fn()
      message.success(okText)
      onRefresh()
      void loadBackups()
    } catch (err) {
      message.error(`操作失败: ${(err as Error).message}`)
    } finally {
      setBusy(null)
    }
  }

  return (
    <Space direction="vertical" size={16} style={{ width: '100%' }}>
      <Row gutter={[16, 16]}>
        <Col xs={24} lg={12}>
          <Card
            size="small"
            title="存储与过期清理维护"
            extra={
              <Popconfirm
                title="立即清理孤儿附件与已过期软删会话？"
                onConfirm={() =>
                  void runAction('purge', async () => {
                    await api.purge()
                  }, '过期存储清理已完成')
                }
              >
                <Button size="small" danger icon={<DeleteOutlined />} loading={busy === 'purge'}>
                  立即清理过期数据
                </Button>
              </Popconfirm>
            }
          >
            <Descriptions size="small" column={2}>
              <Descriptions.Item label="逻辑占用">{formatBytes(overview.storage.logical_bytes)}</Descriptions.Item>
              <Descriptions.Item label="物理占用（去重后）">{formatBytes(overview.storage.physical_bytes)}</Descriptions.Item>
              <Descriptions.Item label="孤儿附件">{overview.storage.orphaned_attachments} 份 ({formatBytes(overview.storage.orphaned_bytes)})</Descriptions.Item>
              <Descriptions.Item label="待完成上传">{overview.totals.pending_uploads}</Descriptions.Item>
              <Descriptions.Item label="孤儿保留">{overview.orphan_retention_hours} 小时</Descriptions.Item>
              <Descriptions.Item label="软删保留">{overview.deleted_room_retention_days} 天</Descriptions.Item>
            </Descriptions>
          </Card>
        </Col>

        <Col xs={24} lg={12}>
          <Card
            size="small"
            title="向量索引与检索引擎"
            extra={
              <Space>
                <Button
                  size="small"
                  icon={<ReloadOutlined />}
                  loading={busy === 'probe'}
                  onClick={() =>
                    void runAction('probe', async () => {
                      await adminExtendedApi.probeVector()
                    }, '向量存储连通性检测完成')
                  }
                >
                  检测连通
                </Button>
                <Button
                  size="small"
                  type="primary"
                  icon={<SyncOutlined />}
                  loading={busy === 'sync'}
                  onClick={() =>
                    void runAction('sync', async () => {
                      await adminExtendedApi.syncIndexes()
                    }, '索引重建同步已触发')
                  }
                >
                  触发重建同步
                </Button>
              </Space>
            }
          >
            <Text type="secondary">
              EchoChat 采用 Hybrid RAG（词法 BM25 + 可选 Qdrant 密集向量 + RRF 融合 + ±2 邻近上下文窗口）。即使未部署外部 Qdrant 节点，词法窗口检索也会自动无缝接管所有会话问答。
            </Text>
            <div style={{ marginTop: 12 }}>
              <Tag color="blue">已分析记忆快照：{telemetry?.ai_summary.analyzed_chats ?? 0} 个会话</Tag>
              <Tag color="purple">活跃主动洞察：{telemetry?.ai_summary.active_insights ?? 0} 条</Tag>
            </div>
          </Card>
        </Col>
      </Row>

      <Card
        size="small"
        title="数据库备份与灾难恢复 (PostgreSQL / SQLite / OSS)"
        extra={
          <Space>
            <Button
              size="small"
              type="primary"
              icon={<CloudUploadOutlined />}
              loading={busy === 'backup'}
              onClick={() =>
                void runAction('backup', async () => {
                  await api.runBackup()
                }, '已触发立即备份')
              }
            >
              立即执行备份
            </Button>
            <Button
              size="small"
              icon={<DownloadOutlined />}
              loading={busy === 'export'}
              onClick={() =>
                void runAction('export', async () => {
                  const token = selectToken(authStore.getState())
                  const resp = await browserFetch('/api/admin/backups/export', {
                    headers: token ? { Authorization: `Bearer ${token}` } : {},
                  })
                  if (!resp.ok) throw new Error(`HTTP ${resp.status}`)
                  const blob = await resp.blob()
                  const url = URL.createObjectURL(blob)
                  const a = document.createElement('a')
                  a.href = url
                  a.download = `echochat-backup-${new Date().toISOString().slice(0, 10)}.bin`
                  a.click()
                  URL.revokeObjectURL(url)
                }, '备份文件已开始下载')
              }
            >
              导出备份包
            </Button>
          </Space>
        }
      >
        {backups ? (
          <Descriptions size="small" column={{ xs: 1, sm: 2, md: 3 }}>
            <Descriptions.Item label="计划备份">{backups.enabled ? <Tag color="success">已开启</Tag> : <Tag>未开启</Tag>}</Descriptions.Item>
            <Descriptions.Item label="计划周期">{backups.interval_minutes} 分钟 / 保留 {backups.retention_count} 份</Descriptions.Item>
            <Descriptions.Item label="目标存储">{backups.target_backend}{backups.oss_bucket ? ` (${backups.oss_bucket})` : ''}</Descriptions.Item>
            <Descriptions.Item label="最近备份">{backups.runs[0]?.completed_at ? new Date(backups.runs[0].completed_at).toLocaleString() : '暂无'}</Descriptions.Item>
            <Descriptions.Item label="最近状态">
              <Tag color={backups.runs[0]?.error ? 'error' : 'success'}>{backups.runs[0]?.error || backups.runs[0]?.status || '正常'}</Tag>
            </Descriptions.Item>
          </Descriptions>
        ) : (
          <Text type="secondary">正在读取备份状态…</Text>
        )}
      </Card>

      <Card size="small" title="推送通道与队列诊断">
        <Table
          size="small"
          rowKey={(r) => `${r.transport}-${r.device_platform}`}
          pagination={false}
          dataSource={telemetry?.push_by_transport ?? []}
          columns={[
            { title: '推送传输通道', dataIndex: 'transport', render: (v: string) => <Tag color="blue">{v.toUpperCase()}</Tag> },
            { title: '客户端平台', dataIndex: 'device_platform' },
            { title: '活跃订阅数', dataIndex: 'count', align: 'right' },
          ]}
        />
      </Card>
    </Space>
  )
}
