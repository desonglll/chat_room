import { useEffect, useState } from 'react'
import {
  Alert,
  App,
  AutoComplete,
  Button,
  Card,
  Col,
  Divider,
  Form,
  Input,
  InputNumber,
  Row,
  Select,
  Space,
  Switch,
  Tabs,
  Tag,
} from 'antd'
import { ApiOutlined, CloudDownloadOutlined, SaveOutlined, ThunderboltOutlined } from '@ant-design/icons'
import {
  adminExtendedApi,
  type AiGatewaySettingsView,
  type TestGatewayResult,
  type UpdateAiGatewayPayload,
} from './adminExtendedApi'
import { AdminAiGovernancePanel } from './AdminAiGovernancePanel'

export function AdminAiConfigTab() {
  const { message } = App.useApp()
  const [form] = Form.useForm<UpdateAiGatewayPayload>()
  const [gateway, setGateway] = useState<AiGatewaySettingsView | null>(null)
  const [remoteModels, setRemoteModels] = useState<string[]>([])
  const [saving, setSaving] = useState(false)
  const [testing, setTesting] = useState(false)
  const [fetchingModels, setFetchingModels] = useState(false)
  const [probeResult, setProbeResult] = useState<TestGatewayResult | null>(null)

  useEffect(() => {
    adminExtendedApi
      .getAiGateway()
      .then((gw) => {
        setGateway(gw)
        form.setFieldsValue({
          enabled: gw.enabled,
          provider: gw.provider,
          base_url: gw.base_url,
          api_key: '',
          chat_model: gw.chat_model,
          fast_model: gw.fast_model,
          vision_model: gw.vision_model,
          embedding_model: gw.embedding_model,
          embedding_base_url: gw.embedding_base_url,
          embedding_api_key: '',
          proactive_enabled: gw.proactive_enabled,
          proactive_cooldown_secs: gw.proactive_cooldown_secs,
          proactive_min_messages: gw.proactive_min_messages,
          composer_assist_enabled: gw.composer_assist_enabled,
          max_context_messages: gw.max_context_messages,
          request_timeout_secs: gw.request_timeout_secs,
          system_prompt_extra: gw.system_prompt_extra,
        })
      })
      .catch((err) => message.error(`加载 AI 网关配置失败: ${(err as Error).message}`))
  }, [])

  const handleSaveGateway = async (values: UpdateAiGatewayPayload) => {
    setSaving(true)
    try {
      const updated = await adminExtendedApi.updateAiGateway(values)
      setGateway(updated)
      form.setFieldsValue({ api_key: '', embedding_api_key: '' })
      message.success('AI 网关配置已保存并热生效（无需重启服务）')
    } catch (err) {
      message.error(`保存失败: ${(err as Error).message}`)
    } finally {
      setSaving(false)
    }
  }

  const handleTest = async () => {
    setTesting(true)
    setProbeResult(null)
    try {
      const vals = form.getFieldsValue()
      const res = await adminExtendedApi.testAiGateway({
        provider: vals.provider,
        base_url: vals.base_url,
        api_key: vals.api_key || undefined,
        chat_model: vals.chat_model,
      })
      setProbeResult(res)
      if (res.ok) message.success(`网关连通正常 (${res.latency_ms} ms)`)
      else message.warning(res.error || '网关测试未通过')
    } catch (err) {
      message.error(`测试请求失败: ${(err as Error).message}`)
    } finally {
      setTesting(false)
    }
  }

  const handleFetchModels = async () => {
    setFetchingModels(true)
    try {
      const vals = form.getFieldsValue()
      const res = await adminExtendedApi.fetchGatewayModels({
        provider: vals.provider,
        base_url: vals.base_url,
        api_key: vals.api_key || undefined,
      })
      setRemoteModels(res.models)
      message.success(`已拉取 ${res.models.length} 个可用模型`)
    } catch (err) {
      message.error(`拉取模型列表失败: ${(err as Error).message}`)
    } finally {
      setFetchingModels(false)
    }
  }

  const modelOptions = remoteModels.map((m) => ({ value: m }))

  return (
    <Tabs
      items={[
        {
          key: 'gateway',
          label: '大模型网关与 AI 能力配置',
          children: (
            <Card
              size="small"
              title={
                <Space>
                  <span>运行时 AI 网关配置</span>
                  {gateway && (
                    <Tag color={gateway.status === 'ready' ? 'success' : gateway.status === 'disabled' ? 'default' : 'warning'}>
                      {gateway.status === 'ready' ? '已就绪' : gateway.status === 'disabled' ? '已关闭' : '缺少密钥/模型'}
                    </Tag>
                  )}
                </Space>
              }
              extra={
                <Space>
                  <Button icon={<CloudDownloadOutlined />} loading={fetchingModels} onClick={handleFetchModels}>
                    拉取模型列表
                  </Button>
                  <Button icon={<ThunderboltOutlined />} loading={testing} onClick={handleTest}>
                    测试连通性
                  </Button>
                </Space>
              }
            >
              {probeResult && (
                <Alert
                  style={{ marginBottom: 16 }}
                  type={probeResult.ok ? 'success' : 'error'}
                  showIcon
                  closable
                  message={
                    probeResult.ok
                      ? `连接成功 · ${probeResult.provider} / ${probeResult.model} · 延迟 ${probeResult.latency_ms} ms`
                      : `连接失败 · ${probeResult.error}`
                  }
                  description={probeResult.reply_preview ? `模型响应: ${probeResult.reply_preview}` : undefined}
                />
              )}

              <Form form={form} layout="vertical" onFinish={handleSaveGateway}>
                <Row gutter={16}>
                  <Col xs={24} sm={8}>
                    <Form.Item name="enabled" label="启用全平台 AI 功能" valuePropName="checked">
                      <Switch checkedChildren="已启用" unCheckedChildren="已关闭" />
                    </Form.Item>
                  </Col>
                  <Col xs={24} sm={8}>
                    <Form.Item name="provider" label="供应商协议" rules={[{ required: true }]}>
                      <Select
                        options={[
                          { value: 'openai_compatible', label: 'OpenAI 兼容网关（中转/自建/OneAPI/LiteLLM）' },
                          { value: 'openai', label: 'OpenAI 官方' },
                          { value: 'anthropic', label: 'Anthropic Claude' },
                          { value: 'gemini', label: 'Google Gemini' },
                        ]}
                      />
                    </Form.Item>
                  </Col>
                  <Col xs={24} sm={8}>
                    <Form.Item name="base_url" label="网关 Base URL" tooltip="例如 https://api.example.com/v1">
                      <Input prefix={<ApiOutlined />} placeholder="https://your-gateway.example/v1" />
                    </Form.Item>
                  </Col>
                </Row>

                <Row gutter={16}>
                  <Col xs={24} md={12}>
                    <Form.Item
                      name="api_key"
                      label={
                        <Space>
                          <span>API Key</span>
                          {gateway?.has_api_key && <Tag color="green">已保存: {gateway.api_key_masked}</Tag>}
                        </Space>
                      }
                      extra="留空保存将保留现有密钥；API Key 永不回传明文或写入日志。"
                    >
                      <Input.Password placeholder="输入新 API Key 以更新（留空保持不变）" autoComplete="off" />
                    </Form.Item>
                  </Col>
                  <Col xs={24} md={6}>
                    <Form.Item name="chat_model" label="主分析与问答模型 (chat_model)" rules={[{ required: true, message: '请输入主模型' }]}>
                      <AutoComplete options={modelOptions} placeholder="如 gpt-4.1 / claude-sonnet-4 / deepseek-chat" />
                    </Form.Item>
                  </Col>
                  <Col xs={24} md={6}>
                    <Form.Item name="fast_model" label="极速建议与改写模型 (fast_model)" tooltip="留空默认复用主模型">
                      <AutoComplete options={modelOptions} placeholder="如 gpt-4.1-mini / gemini-2.5-flash" />
                    </Form.Item>
                  </Col>
                </Row>

                <Row gutter={16}>
                  <Col xs={24} md={8}>
                    <Form.Item name="vision_model" label="视觉多模态模型 (可选)">
                      <AutoComplete options={modelOptions} placeholder="如 gpt-4o / qwen-vl-max" />
                    </Form.Item>
                  </Col>
                  <Col xs={24} md={8}>
                    <Form.Item name="embedding_model" label="向量模型 (可选)">
                      <AutoComplete options={modelOptions} placeholder="如 text-embedding-3-small" />
                    </Form.Item>
                  </Col>
                  <Col xs={24} md={8}>
                    <Form.Item name="embedding_base_url" label="向量接口 Base URL (可选)">
                      <Input placeholder="留空复用主网关地址" />
                    </Form.Item>
                  </Col>
                </Row>

                <Divider titlePlacement="start" plain>主动洞察引擎 & 输入框智能建议</Divider>

                <Row gutter={16}>
                  <Col xs={12} md={6}>
                    <Form.Item name="proactive_enabled" label="主动话题与洞察推送" valuePropName="checked">
                      <Switch checkedChildren="开启" unCheckedChildren="关闭" />
                    </Form.Item>
                  </Col>
                  <Col xs={12} md={6}>
                    <Form.Item name="composer_assist_enabled" label="输入框智能回复与改写" valuePropName="checked">
                      <Switch checkedChildren="开启" unCheckedChildren="关闭" />
                    </Form.Item>
                  </Col>
                  <Col xs={12} md={4}>
                    <Form.Item name="proactive_cooldown_secs" label="主动冷却 (秒)">
                      <InputNumber min={15} max={86400} style={{ width: '100%' }} />
                    </Form.Item>
                  </Col>
                  <Col xs={12} md={4}>
                    <Form.Item name="proactive_min_messages" label="触发消息阈值">
                      <InputNumber min={2} max={200} style={{ width: '100%' }} />
                    </Form.Item>
                  </Col>
                  <Col xs={12} md={4}>
                    <Form.Item name="request_timeout_secs" label="超时 (秒)">
                      <InputNumber min={5} max={300} style={{ width: '100%' }} />
                    </Form.Item>
                  </Col>
                </Row>

                <Form.Item name="system_prompt_extra" label="全局补充系统指令 (可选)">
                  <Input.TextArea rows={2} placeholder="例如：始终使用简洁专业语气，优先输出可执行结论。" />
                </Form.Item>

                <Button type="primary" htmlType="submit" icon={<SaveOutlined />} loading={saving}>
                  保存并热生效
                </Button>
              </Form>
            </Card>
          ),
        },
        { key: 'governance', label: '配额治理与 Token 消费分析', children: <AdminAiGovernancePanel /> },
      ]}
    />
  )
}
