import { useEffect, useState } from 'react'
import {
  App,
  Badge,
  Button,
  Card,
  Input,
  Modal,
  Popconfirm,
  Select,
  Space,
  Table,
  Tag,
  Typography,
} from 'antd'
import { PlusOutlined, ReloadOutlined, SafetyCertificateOutlined, StopOutlined } from '@ant-design/icons'
import type { AdminApi } from '@tg/core'
import { adminExtendedApi, type AdminInviteItem, type AdminUserItem } from './adminExtendedApi'

const { Text } = Typography

interface Props {
  api: AdminApi
}

export function AdminUsersTab({ api }: Props) {
  const { message } = App.useApp()
  const [search, setSearch] = useState('')
  const [status, setStatus] = useState('all')
  const [page, setPage] = useState(1)
  const [total, setTotal] = useState(0)
  const [users, setUsers] = useState<AdminUserItem[]>([])
  const [invites, setInvites] = useState<AdminInviteItem[]>([])
  const [loading, setLoading] = useState(false)
  const [disableTarget, setDisableTarget] = useState<AdminUserItem | null>(null)
  const [disableReason, setDisableReason] = useState('')

  const loadUsers = async (p = page, q = search, st = status) => {
    setLoading(true)
    try {
      const res = await adminExtendedApi.users({ page: p, page_size: 15, search: q, status: st })
      setUsers(res.items)
      setTotal(res.total)
    } catch (err) {
      message.error(`加载用户列表失败: ${(err as Error).message}`)
    } finally {
      setLoading(false)
    }
  }

  const loadInvites = async () => {
    try {
      setInvites(await adminExtendedApi.listInvites())
    } catch {
      /* optional */
    }
  }

  useEffect(() => {
    void loadUsers(1, search, status)
    void loadInvites()
  }, [])

  const toggleAdmin = async (user: AdminUserItem) => {
    try {
      if (user.is_admin) await api.revoke(user.id)
      else await api.grant(user.id)
      message.success(user.is_admin ? `已撤销 ${user.username} 的管理员权限` : `已授予 ${user.username} 系统管理员`)
      void loadUsers()
    } catch (err) {
      message.error(`操作失败: ${(err as Error).message}`)
    }
  }

  const confirmDisable = async () => {
    if (!disableTarget) return
    try {
      await adminExtendedApi.updateUserStatus(disableTarget.id, true, disableReason.trim() || '管理员禁用')
      message.success(`已禁用账号 ${disableTarget.username} 并踢出其所有设备`)
      setDisableTarget(null)
      setDisableReason('')
      void loadUsers()
    } catch (err) {
      message.error(`禁用失败: ${(err as Error).message}`)
    }
  }

  const restoreUser = async (user: AdminUserItem) => {
    try {
      await adminExtendedApi.updateUserStatus(user.id, false, '')
      message.success(`已恢复账号 ${user.username}`)
      void loadUsers()
    } catch (err) {
      message.error(`恢复失败: ${(err as Error).message}`)
    }
  }

  const revokeSessions = async (user: AdminUserItem) => {
    try {
      const res = await adminExtendedApi.revokeUserSessions(user.id)
      message.success(`已注销 ${user.username} 的 ${res.revoked_sessions} 个活跃会话`)
      void loadUsers()
    } catch (err) {
      message.error(`操作失败: ${(err as Error).message}`)
    }
  }

  const createInvite = async () => {
    try {
      const created = await api.createInvite(24)
      void navigator.clipboard?.writeText(created.token)
      message.success(`已生成并复制 24h 邀请码: ${created.token}`)
      void loadInvites()
    } catch (err) {
      message.error(`生成邀请码失败: ${(err as Error).message}`)
    }
  }

  const revokeInvite = async (id: string) => {
    try {
      await adminExtendedApi.revokeInvite(id)
      message.success('邀请码已吊销')
      void loadInvites()
    } catch (err) {
      message.error(`吊销失败: ${(err as Error).message}`)
    }
  }

  return (
    <Space direction="vertical" size={16} style={{ width: '100%' }}>
      <Card
        size="small"
        title={`平台用户目录（共 ${total} 人）`}
        extra={
          <Space wrap>
            <Input.Search
              allowClear
              placeholder="搜索用户名 / 昵称"
              style={{ width: 220 }}
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              onSearch={(val) => {
                setPage(1)
                void loadUsers(1, val, status)
              }}
            />
            <Select
              value={status}
              style={{ width: 120 }}
              onChange={(val) => {
                setStatus(val)
                setPage(1)
                void loadUsers(1, search, val)
              }}
              options={[
                { value: 'all', label: '全部状态' },
                { value: 'active', label: '正常' },
                { value: 'admin', label: '管理员' },
                { value: 'disabled', label: '已禁用' },
              ]}
            />
            <Button icon={<ReloadOutlined />} onClick={() => void loadUsers()} />
          </Space>
        }
      >
        <Table
          size="small"
          rowKey="id"
          loading={loading}
          dataSource={users}
          scroll={{ x: 860 }}
          pagination={{
            current: page,
            pageSize: 15,
            total,
            onChange: (p) => {
              setPage(p)
              void loadUsers(p, search, status)
            },
          }}
          columns={[
            {
              title: '用户',
              render: (_, u) => (
                <Space>
                  <Badge status={u.is_online ? 'success' : 'default'} />
                  <div>
                    <strong>{u.display_name || u.username}</strong>{' '}
                    <Text type="secondary">@{u.username}</Text>
                    {u.is_admin && <Tag color="gold" style={{ marginLeft: 6 }}>管理员</Tag>}
                    {u.has_two_factor && <Tag color="cyan">2FA</Tag>}
                  </div>
                </Space>
              ),
            },
            {
              title: '状态',
              width: 120,
              render: (_, u) =>
                u.disabled_at ? (
                  <Tag color="error" title={u.disabled_reason}>已禁用</Tag>
                ) : (
                  <Tag color="success">正常</Tag>
                ),
            },
            { title: '活跃设备', dataIndex: 'active_sessions', width: 90, align: 'right' },
            { title: '会话数', dataIndex: 'chat_count', width: 80, align: 'right' },
            { title: '消息数', dataIndex: 'message_count', width: 90, align: 'right' },
            {
              title: '注册时间',
              dataIndex: 'created_at',
              width: 150,
              render: (v: string) => new Date(v).toLocaleString(),
            },
            {
              title: '管理操作',
              width: 240,
              render: (_, u) => (
                <Space size={4} wrap>
                  <Popconfirm
                    title={u.is_admin ? '撤销系统管理员权限？' : '授予系统管理员权限？'}
                    onConfirm={() => void toggleAdmin(u)}
                  >
                    <Button size="small" icon={<SafetyCertificateOutlined />}>
                      {u.is_admin ? '撤管' : '设管'}
                    </Button>
                  </Popconfirm>
                  <Popconfirm title="强制注销该用户全部登录会话？" onConfirm={() => void revokeSessions(u)}>
                    <Button size="small">踢下线</Button>
                  </Popconfirm>
                  {u.disabled_at ? (
                    <Button size="small" type="primary" ghost onClick={() => void restoreUser(u)}>
                      恢复
                    </Button>
                  ) : (
                    <Button
                      size="small"
                      danger
                      icon={<StopOutlined />}
                      onClick={() => {
                        setDisableTarget(u)
                        setDisableReason('')
                      }}
                    >
                      禁用
                    </Button>
                  )}
                </Space>
              ),
            },
          ]}
        />
      </Card>

      <Card
        size="small"
        title="注册邀请码管理"
        extra={
          <Button type="primary" size="small" icon={<PlusOutlined />} onClick={() => void createInvite()}>
            生成一次性邀请码
          </Button>
        }
      >
        <Table
          size="small"
          rowKey="token_hash"
          pagination={{ pageSize: 6 }}
          dataSource={invites}
          columns={[
            {
              title: '凭证指纹',
              dataIndex: 'token_hash',
              render: (h: string) => <Text code>{h.slice(0, 14)}…</Text>,
            },
            { title: '创建人', dataIndex: 'created_by_username', render: (v) => v || '-' },
            { title: '使用人', dataIndex: 'used_by_username', render: (v) => v || '-' },
            {
              title: '过期时间',
              dataIndex: 'expires_at',
              render: (v: string) => new Date(v).toLocaleString(),
            },
            {
              title: '状态',
              render: (_, r) =>
                r.used_at ? (
                  <Tag color="blue">已使用</Tag>
                ) : new Date(r.expires_at).getTime() < Date.now() ? (
                  <Tag color="default">已过期</Tag>
                ) : (
                  <Tag color="success">有效</Tag>
                ),
            },
            {
              title: '操作',
              width: 90,
              render: (_, r) =>
                !r.used_at && (
                  <Popconfirm title="确认吊销此邀请码？" onConfirm={() => void revokeInvite(r.token_hash)}>
                    <Button size="small" danger type="link">吊销</Button>
                  </Popconfirm>
                ),
            },
          ]}
        />
      </Card>

      <Modal
        title={`禁用用户 @${disableTarget?.username ?? ''}`}
        open={disableTarget !== null}
        onOk={() => void confirmDisable()}
        onCancel={() => setDisableTarget(null)}
        okButtonProps={{ danger: true }}
        okText="确认禁用并踢出"
      >
        <Input
          placeholder="填写禁用原因（可选）"
          value={disableReason}
          onChange={(e) => setDisableReason(e.target.value)}
        />
      </Modal>
    </Space>
  )
}
