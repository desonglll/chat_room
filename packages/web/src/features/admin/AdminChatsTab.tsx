import { useEffect, useState } from 'react'
import { Alert, App, Button, Card, Input, Popconfirm, Select, Space, Switch, Table, Tag, Typography } from 'antd'
import { DeleteOutlined, LockOutlined, ReloadOutlined, UndoOutlined, UnlockOutlined } from '@ant-design/icons'
import type { AdminApi } from '@tg/core'
import { adminExtendedApi, formatBytes, type AdminChatItem } from './adminExtendedApi'

const { Text } = Typography

interface Props {
  api: AdminApi
  globalLocked: boolean
  onGlobalLockChanged: (locked: boolean) => void
}

export function AdminChatsTab({ api, globalLocked, onGlobalLockChanged }: Props) {
  const { message } = App.useApp()
  const [search, setSearch] = useState('')
  const [chatType, setChatType] = useState('all')
  const [status, setStatus] = useState('all')
  const [page, setPage] = useState(1)
  const [total, setTotal] = useState(0)
  const [chats, setChats] = useState<AdminChatItem[]>([])
  const [loading, setLoading] = useState(false)
  const [lockingGlobal, setLockingGlobal] = useState(false)

  const loadChats = async (p = page, q = search, ct = chatType, st = status) => {
    setLoading(true)
    try {
      const res = await adminExtendedApi.chats({ page: p, page_size: 15, search: q, chat_type: ct, status: st })
      setChats(res.items)
      setTotal(res.total)
    } catch (err) {
      message.error(`加载会话列表失败: ${(err as Error).message}`)
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    void loadChats(1, search, chatType, status)
  }, [])

  const toggleGlobalLock = async (locked: boolean) => {
    setLockingGlobal(true)
    try {
      await api.setGlobalLock(locked)
      onGlobalLockChanged(locked)
      message.success(locked ? '已开启全平台紧急锁群' : '已解除全平台锁群')
      void loadChats()
    } catch (err) {
      message.error(`全局锁群操作失败: ${(err as Error).message}`)
    } finally {
      setLockingGlobal(false)
    }
  }

  const toggleRoomLock = async (chat: AdminChatItem) => {
    try {
      await adminExtendedApi.setRoomLock(chat.id, !chat.is_locked)
      message.success(!chat.is_locked ? `已锁定会话「${chat.title}」` : `已解锁会话「${chat.title}」`)
      void loadChats()
    } catch (err) {
      message.error(`锁群操作失败: ${(err as Error).message}`)
    }
  }

  const handleSoftDelete = async (chat: AdminChatItem) => {
    try {
      await adminExtendedApi.softDeleteChat(chat.id)
      message.success(`已软删除会话「${chat.title}」`)
      void loadChats()
    } catch (err) {
      message.error(`删除失败: ${(err as Error).message}`)
    }
  }

  const handleRestore = async (chat: AdminChatItem) => {
    try {
      await adminExtendedApi.restoreChat(chat.id)
      message.success(`已恢复会话「${chat.title}」`)
      void loadChats()
    } catch (err) {
      message.error(`恢复失败: ${(err as Error).message}`)
    }
  }

  return (
    <Space direction="vertical" size={16} style={{ width: '100%' }}>
      <Alert
        type={globalLocked ? 'error' : 'info'}
        showIcon
        message={globalLocked ? '全局紧急锁群已启用：所有群聊与私聊消息发送及 AI 调用均已暂停' : '全局安全控制：可在紧急情况下一键锁定所有会话'}
        action={
          <Switch
            loading={lockingGlobal}
            checked={globalLocked}
            checkedChildren="已锁群"
            unCheckedChildren="正常"
            onChange={(val) => void toggleGlobalLock(val)}
          />
        }
      />

      <Card
        size="small"
        title={`全平台会话治理（共 ${total} 个）`}
        extra={
          <Space wrap>
            <Input.Search
              allowClear
              placeholder="搜索会话名 / @username"
              style={{ width: 220 }}
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              onSearch={(val) => {
                setPage(1)
                void loadChats(1, val, chatType, status)
              }}
            />
            <Select
              value={chatType}
              style={{ width: 110 }}
              onChange={(v) => {
                setChatType(v)
                setPage(1)
                void loadChats(1, search, v, status)
              }}
              options={[
                { value: 'all', label: '全部类型' },
                { value: 'group', label: '群聊' },
                { value: 'direct', label: '私聊' },
                { value: 'channel', label: '频道' },
              ]}
            />
            <Select
              value={status}
              style={{ width: 110 }}
              onChange={(v) => {
                setStatus(v)
                setPage(1)
                void loadChats(1, search, chatType, v)
              }}
              options={[
                { value: 'all', label: '全部状态' },
                { value: 'active', label: '正常' },
                { value: 'locked', label: '已锁定' },
                { value: 'deleted', label: '已软删' },
              ]}
            />
            <Button icon={<ReloadOutlined />} onClick={() => void loadChats()} />
          </Space>
        }
      >
        <Table
          size="small"
          rowKey="id"
          loading={loading}
          dataSource={chats}
          scroll={{ x: 920 }}
          pagination={{
            current: page,
            pageSize: 15,
            total,
            onChange: (p) => {
              setPage(p)
              void loadChats(p, search, chatType, status)
            },
          }}
          columns={[
            {
              title: '会话',
              render: (_, c) => (
                <div>
                  <strong>{c.title}</strong>
                  {c.username && <Text type="secondary" style={{ marginLeft: 6 }}>@{c.username}</Text>}
                </div>
              ),
            },
            {
              title: '类型',
              dataIndex: 'chat_type',
              width: 80,
              render: (v: string) => <Tag color={v === 'group' ? 'blue' : v === 'channel' ? 'purple' : 'cyan'}>{v}</Tag>,
            },
            {
              title: '状态',
              width: 100,
              render: (_, c) =>
                c.deleted_at ? <Tag color="default">已软删</Tag> : c.is_locked ? <Tag color="error">已锁定</Tag> : <Tag color="success">正常</Tag>,
            },
            {
              title: 'AI 策略',
              dataIndex: 'ai_policy_mode',
              width: 90,
              render: (v: string) => <Tag color={v === 'disabled' ? 'default' : 'geekblue'}>{v}</Tag>,
            },
            { title: '成员', dataIndex: 'member_count', width: 70, align: 'right' },
            { title: '消息', dataIndex: 'message_count', width: 80, align: 'right' },
            { title: '附件存储', dataIndex: 'attachment_bytes', width: 100, align: 'right', render: (v: number) => formatBytes(v) },
            {
              title: '治理操作',
              width: 190,
              render: (_, c) => (
                <Space size={4}>
                  {!c.deleted_at && (
                    <Button
                      size="small"
                      icon={c.is_locked ? <UnlockOutlined /> : <LockOutlined />}
                      onClick={() => void toggleRoomLock(c)}
                    >
                      {c.is_locked ? '解锁' : '锁定'}
                    </Button>
                  )}
                  {c.deleted_at ? (
                    <Button size="small" type="primary" ghost icon={<UndoOutlined />} onClick={() => void handleRestore(c)}>
                      恢复
                    </Button>
                  ) : (
                    <Popconfirm title={`确认软删除会话「${c.title}」？`} onConfirm={() => void handleSoftDelete(c)}>
                      <Button size="small" danger icon={<DeleteOutlined />}>删除</Button>
                    </Popconfirm>
                  )}
                </Space>
              ),
            },
          ]}
        />
      </Card>
    </Space>
  )
}
