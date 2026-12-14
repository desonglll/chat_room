import { useEffect, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { App as AntApp, Button, ConfigProvider, Layout, Menu, Result, Space, Spin, Tag, Typography, theme as antdTheme } from 'antd'
import {
  ArrowLeftOutlined,
  AuditOutlined,
  CloudServerOutlined,
  DashboardOutlined,
  MessageOutlined,
  ReloadOutlined,
  RobotOutlined,
  TeamOutlined,
} from '@ant-design/icons'
import type { AdminApi, AdminOverview, SocialApi } from '@tg/core'
import { adminApi } from './adminApi'
import { adminExtendedApi, type PlatformTelemetry } from './adminExtendedApi'
import { AdminAiConfigTab } from './AdminAiConfigTab'
import { AdminAuditTab } from './AdminAuditTab'
import { AdminChatsTab } from './AdminChatsTab'
import { AdminDashboardTab } from './AdminDashboardTab'
import { AdminInfraTab } from './AdminInfraTab'
import { AdminUsersTab } from './AdminUsersTab'

const { Header, Sider, Content } = Layout
const { Title } = Typography

type TabKey = 'dashboard' | 'ai' | 'users' | 'chats' | 'infra' | 'audit'

interface Props {
  api?: AdminApi
  social?: SocialApi
}

function isDarkDocument(): boolean {
  if (typeof document === 'undefined') return false
  return document.documentElement.dataset.theme === 'dark' || document.documentElement.dataset.theme === 'night'
}

export function AdminPage({ api = adminApi }: Props) {
  const navigate = useNavigate()
  const [dark, setDark] = useState(isDarkDocument)
  const [collapsed, setCollapsed] = useState(false)
  const [activeTab, setActiveTab] = useState<TabKey>('dashboard')
  const [overview, setOverview] = useState<AdminOverview | null>(null)
  const [telemetry, setTelemetry] = useState<PlatformTelemetry | null>(null)
  const [accessState, setAccessState] = useState<'loading' | 'ready' | 'forbidden' | 'error'>('loading')
  const [errorText, setErrorText] = useState('')
  const [refreshing, setRefreshing] = useState(false)

  useEffect(() => {
    if (typeof MutationObserver === 'undefined') return
    const obs = new MutationObserver(() => setDark(isDarkDocument()))
    obs.observe(document.documentElement, { attributes: true, attributeFilter: ['data-theme'] })
    return () => obs.disconnect()
  }, [])

  const loadOverview = async () => {
    setRefreshing(true)
    try {
      const [ov, tel] = await Promise.all([
        api.overview(),
        adminExtendedApi.telemetry().catch(() => null),
      ])
      setOverview(ov)
      setTelemetry(tel)
      setAccessState('ready')
    } catch (err) {
      const msg = (err as Error)?.message ?? ''
      if (msg.includes('403') || msg.includes('401')) {
        setAccessState('forbidden')
      } else {
        setErrorText(msg || '无法加载管理后台数据')
        setAccessState('error')
      }
    } finally {
      setRefreshing(false)
    }
  }

  useEffect(() => {
    if (typeof window === 'undefined' || !api || typeof api.overview !== 'function') return
    void loadOverview()
  }, [api])

  const menuItems = [
    { key: 'dashboard', icon: <DashboardOutlined />, label: '总览看板' },
    { key: 'ai', icon: <RobotOutlined />, label: 'AI 网关与模型' },
    { key: 'users', icon: <TeamOutlined />, label: '用户与邀请' },
    { key: 'chats', icon: <MessageOutlined />, label: '会话与锁群' },
    { key: 'infra', icon: <CloudServerOutlined />, label: '存储·推送·备份' },
    { key: 'audit', icon: <AuditOutlined />, label: '安全审计日志' },
  ]

  return (
    <ConfigProvider
      theme={{
        algorithm: dark ? antdTheme.darkAlgorithm : antdTheme.defaultAlgorithm,
        token: { colorPrimary: '#1677ff', borderRadius: 10 },
      }}
    >
      <AntApp>
        <Layout style={{ minHeight: '100vh', height: '100dvh', overflow: 'hidden' }}>
          <Sider
            collapsible
            collapsed={collapsed}
            onCollapse={setCollapsed}
            breakpoint="lg"
            theme={dark ? 'dark' : 'light'}
            width={220}
            style={{ borderRight: '1px solid rgba(128,128,128,0.16)' }}
          >
            <div style={{ height: 56, display: 'flex', alignItems: 'center', justifyContent: 'center', padding: '0 16px' }}>
              <Title level={5} style={{ margin: 0, whiteSpace: 'nowrap', overflow: 'hidden' }}>
                {collapsed ? 'EC' : 'EchoChat 管理后台'}
              </Title>
            </div>
            <Menu
              mode="inline"
              selectedKeys={[activeTab]}
              items={menuItems}
              onClick={({ key }) => setActiveTab(key as TabKey)}
            />
          </Sider>

          <Layout>
            <Header
              style={{
                height: 56,
                lineHeight: '56px',
                padding: '0 20px',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                background: dark ? '#141414' : '#ffffff',
                borderBottom: '1px solid rgba(128,128,128,0.16)',
              }}
            >
              <Space>
                <Button icon={<ArrowLeftOutlined />} onClick={() => navigate('/')}>返回聊天室</Button>
                {overview && (
                  <Tag color={overview.chat_rooms_locked ? 'error' : 'processing'}>
                    {overview.database_backend.toUpperCase()} · {overview.attachment_backend.toUpperCase()}
                  </Tag>
                )}
              </Space>
              <Space>
                {telemetry && (
                  <Tag color={telemetry.ai_summary.gateway_status === 'ready' ? 'success' : 'default'}>
                    AI: {telemetry.ai_summary.gateway_status === 'ready' ? telemetry.ai_summary.chat_model || 'Ready' : '未启用'}
                  </Tag>
                )}
                <Button icon={<ReloadOutlined />} loading={refreshing} onClick={() => void loadOverview()}>
                  刷新数据
                </Button>
              </Space>
            </Header>

            <Content style={{ padding: 20, overflowY: 'auto' }}>
              {accessState === 'loading' && (
                <div style={{ textAlign: 'center', padding: '80px 0' }}>
                  <Spin size="large" />
                  <div style={{ marginTop: 12 }}>正在加载管理后台…</div>
                </div>
              )}

              {accessState === 'forbidden' && (
                <Result
                  status="403"
                  title="需要系统管理员权限"
                  subTitle="当前账号不是 EchoChat 系统管理员，无法访问全平台管理看板。"
                  extra={<Button type="primary" onClick={() => navigate('/')}>返回聊天室</Button>}
                />
              )}

              {accessState === 'error' && (
                <Result
                  status="error"
                  title="加载失败"
                  subTitle={errorText}
                  extra={<Button type="primary" onClick={() => void loadOverview()}>重试</Button>}
                />
              )}

              {accessState === 'ready' && overview && (
                <>
                  {activeTab === 'dashboard' && <AdminDashboardTab overview={overview} telemetry={telemetry} />}
                  {activeTab === 'ai' && <AdminAiConfigTab />}
                  {activeTab === 'users' && <AdminUsersTab api={api} />}
                  {activeTab === 'chats' && (
                    <AdminChatsTab
                      api={api}
                      globalLocked={overview.chat_rooms_locked}
                      onGlobalLockChanged={(locked) => setOverview((prev) => (prev ? { ...prev, chat_rooms_locked: locked } : prev))}
                    />
                  )}
                  {activeTab === 'infra' && (
                    <AdminInfraTab api={api} overview={overview} telemetry={telemetry} onRefresh={() => void loadOverview()} />
                  )}
                  {activeTab === 'audit' && <AdminAuditTab />}
                </>
              )}
            </Content>
          </Layout>
        </Layout>
      </AntApp>
    </ConfigProvider>
  )
}

export default AdminPage
