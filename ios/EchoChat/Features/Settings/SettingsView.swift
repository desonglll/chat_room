import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState

    @State private var showProfileEditor = false
    @State private var showUsernameEditor = false
    @State private var showPasswordSheet = false
    @State private var showSignOutConfirm = false
    @State private var cacheBytes: Int64 = 0
    @State private var isTestingPush = false

    private var appVersionLabel: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "Echo Chat iOS \(ver) (\(build)) · Pure Native SwiftUI"
    }

    var body: some View {
        @Bindable var state = appState

        List {
            if let user = appState.currentUser {
                Section {
                    Button {
                        Haptics.light()
                        showProfileEditor = true
                    } label: {
                        HStack(spacing: 15) {
                            AvatarView(
                                title: user.effectiveName,
                                avatarEmoji: user.avatarEmoji,
                                seed: user.id,
                                size: 64
                            )
                            VStack(alignment: .leading, spacing: 4) {
                                Text(user.effectiveName)
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(.primary)
                                Text("@\(user.username)")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                if !user.signature.isEmpty {
                                    Text(user.signature)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            Section("账号与安全") {
                if let username = appState.currentUser?.username,
                   let shareURL = URL(string: "\(EchoConfig.serverOrigin)/add/@\(username)") {
                    ShareLink(item: shareURL, subject: Text("在 Echo Chat 添加我为好友")) {
                        Label("分享我的加好友链接", systemImage: "qrcode")
                    }
                }

                Button {
                    showUsernameEditor = true
                } label: {
                    HStack {
                        Label("修改用户名", systemImage: "at")
                        Spacer()
                        Text("@\(appState.currentUser?.username ?? "")")
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .foregroundStyle(.primary)

                Button {
                    showPasswordSheet = true
                } label: {
                    HStack {
                        Label("修改登录密码", systemImage: "key.fill")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .foregroundStyle(.primary)

                NavigationLink {
                    PrivacySettingsView()
                } label: {
                    Label("隐私设置", systemImage: "hand.raised.square.fill")
                }

                NavigationLink {
                    BlockedUsersView()
                } label: {
                    Label("黑名单管理", systemImage: "person.slash.fill")
                }

                NavigationLink {
                    DeviceSessionsView()
                } label: {
                    Label("已登录设备", systemImage: "laptopcomputer.and.iphone")
                }
            }

            Section("通知与推送") {
                Picker("消息提醒详细程度", selection: $state.pushDetailLevel) {
                    ForEach(NotificationDetailLevel.allCases) { level in
                        Text(level.label).tag(level)
                    }
                }

                Text(appState.pushDetailLevel.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Label("APNs 原生推送", systemImage: "bell.badge.fill")
                    Spacer()
                    Text(appState.apnsDeviceToken != nil ? "已注册" : "等待系统令牌")
                        .font(.subheadline)
                        .foregroundStyle(appState.apnsDeviceToken != nil ? .green : .secondary)
                }

                Button {
                    Task { await sendTestPush() }
                } label: {
                    HStack {
                        Label("发送测试推送", systemImage: "paperplane.fill")
                        Spacer()
                        if isTestingPush { ProgressView().scaleEffect(0.8) }
                    }
                }
                .disabled(isTestingPush)
            }

            Section("外观主题") {
                themeLivePreview
                    .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))

                Picker("深浅色模式", selection: $state.appearance) {
                    ForEach(EchoAppearance.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("主题强调色")
                        .font(.subheadline)
                    HStack(spacing: 14) {
                        ForEach(EchoAccent.allCases) { accent in
                            Button {
                                Haptics.selection()
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                    appState.accent = accent
                                }
                            } label: {
                                Circle()
                                    .fill(accent.color)
                                    .frame(width: 32, height: 32)
                                    .overlay {
                                        if appState.accent == accent {
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                    .scaleEffect(appState.accent == accent ? 1.08 : 1.0)
                            }
                            .buttonStyle(TactilePressButtonStyle(scale: 0.9))
                            .accessibilityLabel(accent.label)
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Section("交互与流量优化") {
                Toggle(isOn: $state.hapticsEnabled) {
                    Label("触觉反馈（Haptics）", systemImage: "iphone.radiowaves.left.and.right")
                }

                Toggle(isOn: $state.compressPhotosByDefault) {
                    Label("发送图片默认省流压缩", systemImage: "photo.badge.arrow.down")
                }

                HStack {
                    Label("本地图片缓存", systemImage: "internaldrive")
                    Spacer()
                    Text(DateFormatting.formatBytes(cacheBytes))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Button("清理媒体缓存") {
                    MediaCache.shared.clearDiskCache()
                    cacheBytes = MediaCache.shared.diskCacheBytes()
                    Haptics.success()
                    appState.showToast("已清理本地图片缓存", icon: "sparkles")
                }

                HStack {
                    Label("服务器节点", systemImage: "server.rack")
                    Spacer()
                    Text(EchoConfig.serverOrigin.replacingOccurrences(of: "https://", with: ""))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Button(role: .destructive) {
                    showSignOutConfirm = true
                } label: {
                    HStack {
                        Spacer()
                        Text("退出登录")
                            .fontWeight(.semibold)
                        Spacer()
                    }
                }
            } footer: {
                Text(appVersionLabel)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 8)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.large)
        .onAppear {
            cacheBytes = MediaCache.shared.diskCacheBytes()
        }
        .sheet(isPresented: $showProfileEditor) {
            ProfileEditorSheet()
        }
        .sheet(isPresented: $showUsernameEditor) {
            UsernameEditorSheet()
        }
        .sheet(isPresented: $showPasswordSheet) {
            ChangePasswordSheet()
        }
        .alert("退出登录", isPresented: $showSignOutConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认退出", role: .destructive) {
                Task { await appState.signOut() }
            }
        } message: {
            Text("退出后将停止当前设备的消息推送并清除本地登录凭证。")
        }
    }

    private var themeLivePreview: some View {
        ZStack {
            ChatCanvasBackground(accentColor: appState.accent.color)
            VStack(spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("新配色看起来太舒服了！")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                        Text("15:30")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(EchoColors.incomingBubble, in: BubbleShape(isOutgoing: false, showTail: true))
                    .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
                    Spacer()
                }

                HStack {
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("纯原生 SwiftUI 丝滑质感 ✨")
                            .font(.subheadline)
                            .foregroundStyle(EchoColors.outgoingText)
                        HStack(spacing: 3) {
                            Text("15:31")
                                .font(.caption2)
                                .foregroundStyle(EchoColors.outgoingMeta)
                            HStack(spacing: -4) {
                                Image(systemName: "checkmark")
                                Image(systemName: "checkmark")
                            }
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(appState.accent.color)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(EchoColors.outgoingBubble, in: BubbleShape(isOutgoing: true, showTail: true))
                    .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
                }
            }
            .padding(12)
        }
        .frame(height: 132)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func sendTestPush() async {
        isTestingPush = true
        defer { isTestingPush = false }
        do {
            let res = try await appState.api.sendTestPush(token: appState.token, deviceToken: appState.apnsDeviceToken)
            Haptics.success()
            appState.showToast("测试推送已发送（成功 \(res.sent)，失败 \(res.failed)）", icon: "bell.badge.fill")
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }
}

private struct ProfileEditorSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var displayName = ""
    @State private var signature = ""
    @State private var avatarEmoji = ""
    @State private var isSaving = false

    private let avatarPresets = ["", "🦊", "🐱", "🐼", "🚀", "🌊", "⚡️", "🌙", "🎧", "🍀"]

    var body: some View {
        NavigationStack {
            Form {
                Section("个人资料") {
                    TextField("显示名称", text: $displayName)
                    TextField("个性签名", text: $signature, axis: .vertical)
                        .lineLimit(2...4)
                }

                Section("头像表情（留空使用名字首字母）") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(avatarPresets, id: \.self) { emoji in
                                Button {
                                    Haptics.selection()
                                    avatarEmoji = emoji
                                } label: {
                                    ZStack {
                                        Circle()
                                            .fill(avatarEmoji == emoji ? appState.accent.color.opacity(0.2) : Color(UIColor.secondarySystemFill))
                                            .frame(width: 44, height: 44)
                                        Text(emoji.isEmpty ? "默认" : emoji)
                                            .font(emoji.isEmpty ? .caption.weight(.semibold) : .title2)
                                    }
                                    .overlay(
                                        Circle().stroke(avatarEmoji == emoji ? appState.accent.color : .clear, lineWidth: 2)
                                    )
                                }
                                .buttonStyle(TactilePressButtonStyle(scale: 0.92))
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("编辑个人资料")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { Task { await save() } }
                        .fontWeight(.semibold)
                        .disabled(isSaving)
                }
            }
            .onAppear {
                displayName = appState.currentUser?.displayName ?? ""
                signature = appState.currentUser?.signature ?? ""
                avatarEmoji = appState.currentUser?.avatarEmoji ?? ""
            }
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            let updated = try await appState.api.updateProfile(
                token: appState.token,
                displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
                signature: signature.trimmingCharacters(in: .whitespacesAndNewlines),
                avatarEmoji: avatarEmoji
            )
            appState.currentUser = updated
            Haptics.success()
            appState.showToast("个人资料已更新")
            dismiss()
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }
}

private struct UsernameEditorSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var username = ""
    @State private var checkResult: UsernameCheckResponse?
    @State private var isChecking = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("@")
                            .foregroundStyle(.secondary)
                        TextField("输入新用户名", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if isChecking {
                            ProgressView().scaleEffect(0.8)
                        }
                    }
                } header: {
                    Text("用户名（支持字母、数字、下划线）")
                } footer: {
                    if let checkResult {
                        Text(checkResult.available
                             ? "✓ @\(checkResult.normalized) 可以使用"
                             : "✕ \(checkResult.reason ?? "该用户名已被占用")")
                        .foregroundStyle(checkResult.available ? .green : .red)
                    } else if let errorMessage {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("修改用户名")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { Task { await save() } }
                        .fontWeight(.semibold)
                        .disabled(!(checkResult?.available ?? false) || isSaving)
                }
            }
            .onAppear {
                username = appState.currentUser?.username ?? ""
            }
            .onChange(of: username) { _, next in
                let trimmed = next.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, trimmed != appState.currentUser?.username else {
                    checkResult = nil
                    return
                }
                Task { await check(trimmed) }
            }
        }
    }

    private func check(_ candidate: String) async {
        isChecking = true
        defer { isChecking = false }
        checkResult = try? await appState.api.checkUsername(token: appState.token, username: candidate)
    }

    private func save() async {
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            let updated = try await appState.api.updateUsername(token: appState.token, username: trimmed)
            appState.currentUser = updated
            Haptics.success()
            appState.showToast("用户名已修改为 @\(updated.username)")
            dismiss()
        } catch {
            Haptics.error()
            errorMessage = error.localizedDescription
        }
    }
}

private struct ChangePasswordSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    private var canSave: Bool {
        !currentPassword.isEmpty && newPassword.count >= 6 && newPassword == confirmPassword && !isSaving
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("验证与新密码") {
                    SecureField("当前密码", text: $currentPassword)
                    SecureField("新密码（至少 6 位）", text: $newPassword)
                    SecureField("确认新密码", text: $confirmPassword)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                }
            }
            .navigationTitle("修改密码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("更新") { Task { await save() } }
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                }
            }
        }
    }

    private func save() async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            try await appState.api.changePassword(
                token: appState.token,
                currentPassword: currentPassword,
                newPassword: newPassword
            )
            Haptics.success()
            appState.showToast("密码已更新")
            dismiss()
        } catch {
            Haptics.error()
            errorMessage = error.localizedDescription
        }
    }
}
