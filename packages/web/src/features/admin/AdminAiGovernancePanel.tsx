import { useEffect, useState } from 'react'
import { App, Button, Card, Form, InputNumber, Segmented, Space, Switch, Table, Typography } from 'antd'
import { adminExtendedApi, type AiGovernanceSettings, type AiUsageReport } from './adminExtendedApi'

const { Text } = Typography

export function AdminAiGovernancePanel() {
  const { message } = App.useApp()
  const [govForm] = Form.useForm()
  const [gov, setGov] = useState<AiGovernanceSettings | null>(null)
  const [usage, setUsage] = useState<AiUsageReport | null>(null)
  const [usageGroup, setUsageGroup] = useState<'feature' | 'model' | 'room' | 'user'>('feature')

  useEffect(() => {
    adminExtendedApi
      .getAiGovernance()
      .then((g) => {
        setGov(g)
        govForm.setFieldsValue({
          max_concurrent_runs: g.max_concurrent_runs,
          daily_user_token_limit: g.daily_user_token_limit,
          daily_room_token_limit: g.daily_room_token_limit,
          allowlist_enabled: g.allowlist_enabled,
        })
      })
      .catch(() => undefined)
  }, [])

  useEffect(() => {
    adminExtendedApi.getAiUsage(usageGroup).then(setUsage).catch(() => undefined)
  }, [usageGroup])

  const handleSaveGovernance = async (vals: {
    max_concurrent_runs: number
    daily_user_token_limit?: number | null
    daily_room_token_limit?: number | null
    allowlist_enabled: boolean
  }) => {
    if (!gov) return
    try {
      const next = await adminExtendedApi.updateAiGovernance({
        max_concurrent_runs: vals.max_concurrent_runs,
        daily_user_token_limit: vals.daily_user_token_limit ?? null,
        daily_room_token_limit: vals.daily_room_token_limit ?? null,
        allowlist_enabled: vals.allowlist_enabled,
        models: gov.models.map((m) => ({
          id: m.id,
          allowed: m.allowed,
          input_price_micros_per_million: m.input_price_micros_per_million,
          output_price_micros_per_million: m.output_price_micros_per_million,
        })),
      })
      setGov(next)
      message.success('AI 限流与配额治理已更新')
    } catch (err) {
      message.error(`保存治理配置失败: ${(err as Error).message}`)
    }
  }

  return (
    <Space direction="vertical" size={16} style={{ width: '100%' }}>
      <Card size="small" title="全局限流与日预算治理">
        <Form form={govForm} layout="inline" onFinish={handleSaveGovernance} style={{ rowGap: 12 }}>
          <Form.Item name="max_concurrent_runs" label="最大并发任务">
            <InputNumber min={1} max={100} />
          </Form.Item>
          <Form.Item name="daily_user_token_limit" label="用户日 Token 上限">
            <InputNumber min={1000} placeholder="不限" />
          </Form.Item>
          <Form.Item name="daily_room_token_limit" label="会话日 Token 上限">
            <InputNumber min={1000} placeholder="不限" />
          </Form.Item>
          <Form.Item name="allowlist_enabled" label="模型白名单" valuePropName="checked">
            <Switch />
          </Form.Item>
          <Form.Item>
            <Button type="primary" htmlType="submit">保存治理规则</Button>
          </Form.Item>
        </Form>
      </Card>

      <Card
        size="small"
        title="近 30 日 AI 消费明细"
        extra={
          <Segmented
            value={usageGroup}
            onChange={(v) => setUsageGroup(v as 'feature' | 'model' | 'room' | 'user')}
            options={[
              { label: '按功能', value: 'feature' },
              { label: '按模型', value: 'model' },
              { label: '按会话', value: 'room' },
              { label: '按用户', value: 'user' },
            ]}
          />
        }
      >
        <Table
          size="small"
          rowKey="key"
          dataSource={usage?.items ?? []}
          pagination={{ pageSize: 10 }}
          columns={[
            { title: '维度', dataIndex: 'label' },
            { title: '调用次数', dataIndex: 'runs', align: 'right' },
            {
              title: '成功 / 失败',
              align: 'right',
              render: (_, r) => (
                <Text>
                  {r.completed_runs} / <Text type={r.failed_runs > 0 ? 'danger' : 'secondary'}>{r.failed_runs}</Text>
                </Text>
              ),
            },
            { title: '输入 Tokens', dataIndex: 'input_tokens', align: 'right', render: (v: number) => v.toLocaleString() },
            { title: '输出 Tokens', dataIndex: 'output_tokens', align: 'right', render: (v: number) => v.toLocaleString() },
            { title: '总 Tokens', dataIndex: 'total_tokens', align: 'right', render: (v: number) => <strong>{v.toLocaleString()}</strong> },
            { title: '平均耗时', align: 'right', render: (_, r) => `${r.runs ? Math.round(r.duration_ms / r.runs) : 0} ms` },
          ]}
        />
      </Card>
    </Space>
  )
}
