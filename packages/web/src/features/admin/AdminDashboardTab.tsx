import { Badge, Card, Col, Descriptions, Progress, Row, Space, Statistic, Table, Tag, Typography } from 'antd'
import {
  CloudServerOutlined,
  DatabaseOutlined,
  MessageOutlined,
  RobotOutlined,
  TeamOutlined,
  ThunderboltOutlined,
} from '@ant-design/icons'
import type { AdminOverview } from '@tg/core'
import { formatBytes, type PlatformTelemetry } from './adminExtendedApi'

const { Text } = Typography

interface Props {
  overview: AdminOverview
  telemetry: PlatformTelemetry | null
}

function formatUptime(secs: number): string {
  const days = Math.floor(secs / 86400)
  const hours = Math.floor((secs % 86400) / 3600)
  const mins = Math.floor((secs % 3600) / 60)
  if (days > 0) return `${days}天 ${hours}小时`
  if (hours > 0) return `${hours}小时 ${mins}分`
  return `${mins}分钟`
}

export function AdminDashboardTab({ overview, telemetry }: Props) {
  const maxMsgs = Math.max(1, ...(telemetry?.activity_7d.map((d) => d.messages) ?? [1]))
  const totalStorage = Math.max(
    1,
    telemetry?.storage_by_category.reduce((acc, item) => acc + item.bytes, 0) ?? 1,
  )

  return (
    <Space direction="vertical" size={16} style={{ width: '100%' }}>
      <Row gutter={[16, 16]}>
        <Col xs={12} sm={8} lg={4}>
          <Card size="small">
            <Statistic title="注册用户" value={overview.totals.users} prefix={<TeamOutlined />} />
            <Text type="secondary" style={{ fontSize: 12 }}>活跃会话 {overview.totals.active_sessions}</Text>
          </Card>
        </Col>
        <Col xs={12} sm={8} lg={4}>
          <Card size="small">
            <Statistic
              title="在线用户 / WS"
              value={overview.online_users}
              suffix={`/ ${overview.websocket_connections}`}
              prefix={<ThunderboltOutlined />}
              valueStyle={{ color: '#1677ff' }}
            />
            <Text type="secondary" style={{ fontSize: 12 }}>当前实时连接</Text>
          </Card>
        </Col>
        <Col xs={12} sm={8} lg={4}>
          <Card size="small">
            <Statistic title="消息总量" value={overview.totals.messages} prefix={<MessageOutlined />} />
            <Text type="secondary" style={{ fontSize: 12 }}>近 24h +{overview.totals.messages_24h}</Text>
          </Card>
        </Col>
        <Col xs={12} sm={8} lg={4}>
          <Card size="small">
            <Statistic title="活跃会话" value={overview.totals.active_rooms} prefix={<CloudServerOutlined />} />
            <Text type="secondary" style={{ fontSize: 12 }}>软删 {overview.totals.soft_deleted_rooms}</Text>
          </Card>
        </Col>
        <Col xs={12} sm={8} lg={4}>
          <Card size="small">
            <Statistic
              title="附件物理占用"
              value={formatBytes(overview.storage.physical_bytes)}
              prefix={<DatabaseOutlined />}
            />
            <Text type="secondary" style={{ fontSize: 12 }}>
              共 {overview.totals.attachments} 份（24h +{overview.totals.attachments_24h}）
            </Text>
          </Card>
        </Col>
        <Col xs={12} sm={8} lg={4}>
          <Card size="small">
            <Statistic
              title="AI 24h 调用"
              value={telemetry?.ai_summary.total_runs_24h ?? 0}
              prefix={<RobotOutlined />}
              valueStyle={{
                color: telemetry?.ai_summary.gateway_status === 'ready' ? '#52c41a' : '#faad14',
              }}
            />
            <Text type="secondary" style={{ fontSize: 12 }}>
              Tokens {(telemetry?.ai_summary.total_tokens_24h ?? 0).toLocaleString()}
            </Text>
          </Card>
        </Col>
      </Row>

      <Row gutter={[16, 16]}>
        <Col xs={24} lg={14}>
          <Card title="近 7 日消息与 AI 活跃趋势" size="small">
            <div style={{ display: 'flex', alignItems: 'flex-end', gap: 12, height: 180, paddingTop: 12 }}>
              {(telemetry?.activity_7d ?? []).map((pt) => {
                const h = Math.max(8, Math.round((pt.messages / maxMsgs) * 130))
                return (
                  <div key={pt.day} style={{ flex: 1, display: 'flex', flexDirection: 'column', alignItems: 'center', gap: 4 }}>
                    <Text style={{ fontSize: 11 }}>{pt.messages}</Text>
                    <div
                      style={{
                        width: '72%',
                        maxWidth: 42,
                        height: h,
                        borderRadius: '6px 6px 2px 2px',
                        background: 'linear-gradient(180deg, #1677ff 0%, #69b1ff 100%)',
                        transition: 'height 0.25s ease',
                      }}
                      title={`${pt.day}: ${pt.messages} 条消息 · ${pt.new_users} 新用户 · ${pt.ai_runs} 次 AI`}
                    />
                    <Text type="secondary" style={{ fontSize: 11 }}>{pt.day}</Text>
                    <Tag color="purple" style={{ margin: 0, fontSize: 10 }}>AI {pt.ai_runs}</Tag>
                  </div>
                )
              })}
            </div>
          </Card>
        </Col>

        <Col xs={24} lg={10}>
          <Card
            title="系统运行与健康矩阵"
            size="small"
            extra={
              overview.chat_rooms_locked ? (
                <Tag color="error">全局锁群开启</Tag>
              ) : (
                <Tag color="success">正常运行</Tag>
              )
            }
          >
            <Descriptions size="small" column={2} style={{ marginBottom: 12 }}>
              <Descriptions.Item label="运行时长">{formatUptime(overview.runtime.uptime_seconds)}</Descriptions.Item>
              <Descriptions.Item label="平均延迟">{overview.runtime.average_latency_ms.toFixed(1)} ms</Descriptions.Item>
              <Descriptions.Item label="请求总数">{overview.runtime.requests.toLocaleString()}</Descriptions.Item>
              <Descriptions.Item label="5xx 失败">{overview.runtime.failures}</Descriptions.Item>
              <Descriptions.Item label="数据库">{overview.database_backend}</Descriptions.Item>
              <Descriptions.Item label="对象存储">{overview.attachment_backend}</Descriptions.Item>
            </Descriptions>
            <Space wrap size={[8, 8]}>
              {overview.services.items.map((svc) => (
                <Tag key={svc.id} style={{ padding: '2px 8px' }}>
                  <Badge
                    status={svc.state === 'healthy' ? 'success' : svc.state === 'disabled' ? 'default' : 'error'}
                    text={`${svc.label}${svc.latency_ms != null ? ` (${svc.latency_ms}ms)` : ''}`}
                  />
                </Tag>
              ))}
            </Space>
          </Card>
        </Col>
      </Row>

      <Row gutter={[16, 16]}>
        <Col xs={24} lg={12}>
          <Card title="活跃会话排行 Top 10" size="small">
            <Table
              size="small"
              rowKey="id"
              pagination={false}
              dataSource={overview.top_rooms}
              columns={[
                { title: '会话名称', dataIndex: 'name', ellipsis: true },
                { title: '消息数', dataIndex: 'messages', width: 90, align: 'right' },
                { title: '成员', dataIndex: 'active_members', width: 70, align: 'right' },
              ]}
            />
          </Card>
        </Col>

        <Col xs={24} lg={12}>
          <Card title="存储媒体分类 & 推送通道分布" size="small">
            <Space direction="vertical" size={10} style={{ width: '100%' }}>
              {(telemetry?.storage_by_category ?? []).map((item) => (
                <div key={item.category}>
                  <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: 12 }}>
                    <span>{item.category.toUpperCase()} ({item.count} 份)</span>
                    <span>{formatBytes(item.bytes)}</span>
                  </div>
                  <Progress percent={Math.round((item.bytes / totalStorage) * 100)} showInfo={false} size="small" />
                </div>
              ))}
              <div style={{ borderTop: '1px solid rgba(128,128,128,0.18)', paddingTop: 10 }}>
                <Text strong style={{ fontSize: 12 }}>
                  客户端推送订阅（总计 {telemetry?.push_queue.total_subscriptions ?? 0}，待发任务{' '}
                  {(telemetry?.push_queue.pending_delivery_jobs ?? 0) + (telemetry?.push_queue.pending_message_jobs ?? 0)}）
                </Text>
                <div style={{ marginTop: 8, display: 'flex', gap: 8, flexWrap: 'wrap' }}>
                  {(telemetry?.push_by_transport ?? []).map((p) => (
                    <Tag key={`${p.transport}-${p.device_platform}`} color="blue">
                      {p.transport} / {p.device_platform}: {p.count}
                    </Tag>
                  ))}
                  {!telemetry?.push_by_transport.length && <Text type="secondary">暂无活跃推送订阅</Text>}
                </div>
              </div>
            </Space>
          </Card>
        </Col>
      </Row>
    </Space>
  )
}
