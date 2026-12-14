import SwiftUI

struct PrivacySettingsView: View {
    @Environment(AppState.self) private var appState
    @State private var rules: [PrivacyRule] = []
    @State private var isLoading = true

    private let tiers: [(id: String, label: String)] = [
        ("everybody", "所有人"),
        ("contacts", "仅联系人"),
        ("nobody", "无人"),
    ]

    var body: some View {
        List {
            if isLoading && rules.isEmpty {
                HStack {
                    Spacer()
                    ProgressView("加载隐私设置…")
                        .padding(.vertical, 32)
                    Spacer()
                }
            } else {
                Section {
                    ForEach($rules) { $rule in
                        Picker(rule.localizedTitle, selection: Binding(
                            get: { rule.tier },
                            set: { newTier in
                                let old = rule.tier
                                rule.tier = newTier
                                Task { await saveRule(key: rule.key, tier: newTier, fallback: old) }
                            }
                        )) {
                            ForEach(tiers, id: \.id) { tier in
                                Text(tier.label).tag(tier.id)
                            }
                        }
                    }
                } header: {
                    Text("隐私权限")
                } footer: {
                    Text("修改后实时同步至云端，所有设备即刻生效。")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("隐私设置")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            isLoading = rules.isEmpty
            defer { isLoading = false }
            if let res = try? await appState.api.getPrivacySettings(token: appState.token) {
                rules = res.rules
            }
        }
    }

    private func saveRule(key: String, tier: String, fallback: String) async {
        Haptics.selection()
        do {
            _ = try await appState.api.updatePrivacyRule(token: appState.token, key: key, tier: tier)
            appState.showToast("隐私设置已更新", icon: "lock.shield.fill")
        } catch {
            if let idx = rules.firstIndex(where: { $0.key == key }) {
                rules[idx].tier = fallback
            }
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }
}

struct BlockedUsersView: View {
    @Environment(AppState.self) private var appState
    @State private var blocked: [SocialUser] = []
    @State private var isLoading = true

    var body: some View {
        List {
            if isLoading && blocked.isEmpty {
                HStack {
                    Spacer()
                    ProgressView("加载黑名单…")
                        .padding(.vertical, 32)
                    Spacer()
                }
            } else if blocked.isEmpty {
                ContentUnavailableView(
                    "黑名单为空",
                    systemImage: "hand.raised.slash",
                    description: Text("你拉黑的用户将显示在这里，无法再向你发送好友申请或消息")
                )
                .listRowSeparator(.hidden)
            } else {
                ForEach(blocked) { user in
                    HStack(spacing: 12) {
                        AvatarView(title: user.effectiveName, avatarEmoji: user.avatarEmoji, seed: user.id, size: 42)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.effectiveName).font(.body.weight(.medium))
                            Text("@\(user.username)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("解除") {
                            Task { await unblock(user) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .swipeActions(edge: .trailing) {
                        Button("解除拉黑") {
                            Task { await unblock(user) }
                        }
                        .tint(.orange)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("黑名单")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        isLoading = blocked.isEmpty
        defer { isLoading = false }
        if let list = try? await appState.api.listBlocks(token: appState.token) {
            blocked = list
        }
    }

    private func unblock(_ user: SocialUser) async {
        do {
            try await appState.api.unblockUser(token: appState.token, userId: user.id)
            blocked.removeAll { $0.id == user.id }
            Haptics.success()
            appState.showToast("已将 @\(user.username) 移出黑名单")
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }
}

struct DeviceSessionsView: View {
    @Environment(AppState.self) private var appState
    @State private var sessions: [DeviceSession] = []
    @State private var isLoading = true
    @State private var showRevokeOthersConfirm = false

    private var currentSession: DeviceSession? {
        sessions.first(where: \.current)
    }

    private var otherSessions: [DeviceSession] {
        sessions.filter { !$0.current }
    }

    var body: some View {
        List {
            if isLoading && sessions.isEmpty {
                HStack {
                    Spacer()
                    ProgressView("加载设备列表…")
                        .padding(.vertical, 32)
                    Spacer()
                }
            } else {
                if let current = currentSession {
                    Section("当前设备") {
                        sessionRow(current, isCurrent: true)
                    }
                }

                Section("其他已登录设备（\(otherSessions.count)）") {
                    if otherSessions.isEmpty {
                        Text("目前仅在当前设备登录")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(otherSessions) { session in
                            sessionRow(session, isCurrent: false)
                                .swipeActions(edge: .trailing) {
                                    Button("下线", role: .destructive) {
                                        Task { await revoke(session) }
                                    }
                                }
                        }

                        Button(role: .destructive) {
                            showRevokeOthersConfirm = true
                        } label: {
                            Label("下线其他所有设备", systemImage: "xmark.shield")
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("已登录设备")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .alert("下线其他所有设备？", isPresented: $showRevokeOthersConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认下线", role: .destructive) {
                Task { await revokeAllOthers() }
            }
        } message: {
            Text("除当前 iPhone 外，其他所有网页端与移动端登录会话都将立即失效。")
        }
    }

    private func sessionRow(_ session: DeviceSession, isCurrent: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: isCurrent ? "iphone" : "laptopcomputer")
                .font(.title3)
                .foregroundStyle(isCurrent ? appState.accent.color : .secondary)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(session.deviceName.isEmpty ? "Echo Client" : session.deviceName)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    if isCurrent {
                        Text("本机")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.green.opacity(0.14), in: Capsule())
                    }
                }
                Text("\(session.ipHint ?? "未知 IP") · 最近活跃 \(DateFormatting.chatListTime(session.lastUsedAt))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func load() async {
        isLoading = sessions.isEmpty
        defer { isLoading = false }
        if let list = try? await appState.api.listDeviceSessions(token: appState.token) {
            sessions = list
        }
    }

    private func revoke(_ session: DeviceSession) async {
        do {
            try await appState.api.revokeDeviceSession(token: appState.token, sessionId: session.id)
            sessions.removeAll { $0.id == session.id }
            Haptics.success()
            appState.showToast("已将该设备下线")
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func revokeAllOthers() async {
        do {
            try await appState.api.revokeOtherDeviceSessions(token: appState.token)
            sessions.removeAll { !$0.current }
            Haptics.success()
            appState.showToast("已下线所有其他设备", icon: "checkmark.shield.fill")
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }
}
