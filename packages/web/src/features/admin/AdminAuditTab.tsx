import { useEffect, useState } from 'react'
import { Button, Card, Input, Segmented, Space, Table, Tag, Typography } from 'antd'
import { ReloadOutlined } from '@ant-design/icons'
import { adminExtendedApi, type AuditEventItem } from './adminExtendedApi'

const { Text } = Typography

export function AdminAuditTab() {
  const [scope, setScope] = useState<'all' | 'system' | 'room'>('all')
  const [actor, setActor] = useState('')
  const [items, setItems] = useState<AuditEventItem[]>([])
  const [loading, setLoading] = useState(false)

  const load = async (s = scope, a = actor) => {
    setLoading(true)
    try {
      const res = await adminExtendedApi.auditEvents({ scope: s, actor: a, limit: 80 })
      setItems(res.items)
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    void load()
  }, [])

  return (
    <Card
      size="small"
      title="全平台安全与操作审计日志"
      extra={
        <Space wrap>
          <Segmented
            value={scope}
            onChange={(v) => {
              const next = v as 'all' | 'system' | 'room'
              setScope(next)
              void load(next, actor)
            }}
            options={[
              { label: '全部', value: 'all' },
              { label: '系统管理', value: 'system' },
              { label: '会话治理', value: 'room' },
            ]}
          />
          <Input.Search
            allowClear
            placeholder="按操作人筛选"
            style={{ width: 180 }}
            value={actor}
            onChange={(e) => setActor(e.target.value)}
            onSearch={(val) => void load(scope, val)}
          />
          <Button icon={<ReloadOutlined />} onClick={() => void load()} />
        </Space>
      }
    >
      <Table
        size="small"
        rowKey="id"
        loading={loading}
        dataSource={items}
        scroll={{ x: 820 }}
        pagination={{ pageSize: 15 }}
        columns={[
          {
            title: '时间',
            dataIndex: 'created_at',
            width: 165,
            render: (v: string) => new Date(v).toLocaleString(),
          },
          {
            title: '范围',
            dataIndex: 'scope',
            width: 85,
            render: (v: string) => <Tag color={v === 'system' ? 'gold' : 'blue'}>{v}</Tag>,
          },
          { title: '操作人', dataIndex: 'actor_username', width: 120 },
          { title: '事件类型', dataIndex: 'event_type', width: 210, render: (v: string) => <Text code>{v}</Text> },
          {
            title: '目标',
            width: 180,
            render: (_, r) => (r.target_type ? `${r.target_type}:${r.target_id?.slice(0, 8) ?? ''}` : '-'),
          },
          {
            title: '详情',
            render: (_, r) => {
              const entries = Object.entries(r.details)
              if (!entries.length) return <Text type="secondary">-</Text>
              return (
                <Space wrap size={[4, 4]}>
                  {entries.map(([k, v]) => (
                    <Tag key={k} style={{ margin: 0 }}>{k}={v}</Tag>
                  ))}
                </Space>
              )
            },
          },
        ]}
      />
    </Card>
  )
}
