import SwiftUI

struct AddContactSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [SocialUser] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var busyUserId: String?
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var isFieldFocused: Bool

    private var myAddURL: URL? {
        guard let username = appState.currentUser?.username, !username.isEmpty else { return nil }
        return URL(string: "\(EchoConfig.serverOrigin)/add/@\(username)")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("输入 @用户名 或昵称查找用户", text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .focused($isFieldFocused)
                            .onSubmit { triggerSearch(immediate: true) }

                        if !query.isEmpty {
                            Button {
                                query = ""
                                results = []
                                hasSearched = false
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Button {
                        triggerSearch(immediate: true)
                    } label: {
                        HStack {
                            Spacer()
                            if isSearching {
                                ProgressView()
                                    .controlSize(.small)
                                    .padding(.trailing, 4)
                            }
                            Text("搜索用户")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                        }
                    }
                    .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching)
                } header: {
                    Text("查找账号")
                } footer: {
                    Text("支持精确输入 @username（如 @alice）或按昵称关键词模糊搜索")
                }

                if !results.isEmpty {
                    Section("搜索结果（\(results.count)）") {
                        ForEach(results) { user in
                            resultRow(user)
                        }
                    }
                } else if hasSearched && !isSearching {
                    Section {
                        ContentUnavailableView(
                            "未找到该用户",
                            systemImage: "person.slash",
                            description: Text("请检查 @用户名 拼写是否正确")
                        )
                    }
                }

                if let me = appState.currentUser {
                    Section("我的账号名片") {
                        HStack(spacing: 12) {
                            AvatarView(
                                title: me.effectiveName,
                                avatarEmoji: me.avatarEmoji,
                                seed: me.id,
                                size: 46
                            )
                            VStack(alignment: .leading, spacing: 3) {
                                Text(me.effectiveName)
                                    .font(.body.weight(.semibold))
                                Text("@\(me.username)")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 2)

                        Button {
                            UIPasteboard.general.string = "@\(me.username)"
                            Haptics.light()
                            appState.showToast("已复制 @\(me.username)", icon: "doc.on.doc.fill")
                        } label: {
                            Label("复制我的用户名", systemImage: "doc.on.doc")
                        }

                        if let url = myAddURL {
                            ShareLink(item: url, subject: Text("在 Echo Chat 添加我为好友")) {
                                Label("分享我的加好友链接", systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("添加联系人")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    isFieldFocused = true
                }
            }
            .onChange(of: query) { _, next in
                let cleaned = next.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "@", with: "")
                if cleaned.count >= 2 {
                    triggerSearch(immediate: false)
                } else if cleaned.isEmpty {
                    searchTask?.cancel()
                    results = []
                    hasSearched = false
                }
            }
        }
    }

    private func resultRow(_ user: SocialUser) -> some View {
        let isSelf = user.id == appState.currentUser?.id
        return HStack(spacing: 12) {
            AvatarView(
                title: user.effectiveName,
                avatarEmoji: user.avatarEmoji,
                seed: user.id,
                size: 46
            )
            VStack(alignment: .leading, spacing: 3) {
                Text(user.effectiveName)
                    .font(.body.weight(.semibold))
                Text("@\(user.username)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !user.signature.isEmpty {
                    Text(user.signature)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if isSelf {
                Text("我自己")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            } else {
                actionControls(for: user)
            }
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func actionControls(for user: SocialUser) -> some View {
        switch user.relationship {
        case "friend":
            Button("发消息") {
                Task { await openDirect(user) }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

        case "incoming":
            Button("同意申请") {
                Task { await acceptIncoming(user) }
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .controlSize(.small)
            .disabled(busyUserId == user.id)

        case "outgoing":
            Button("撤回申请") {
                Task { await cancelOutgoing(user) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(busyUserId == user.id)

        case "blocked":
            Button("解除拉黑") {
                Task { await unblock(user) }
            }
            .buttonStyle(.bordered)
            .tint(.orange)
            .controlSize(.small)
            .disabled(busyUserId == user.id)

        default:
            HStack(spacing: 6) {
                Button {
                    Task { await openDirect(user) }
                } label: {
                    Image(systemName: "bubble.right.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("直接发起私聊")

                Button("加好友") {
                    Task { await sendRequest(user) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(busyUserId == user.id)
            }
        }
    }

    private func triggerSearch(immediate: Bool) {
        searchTask?.cancel()
        let cleaned = query.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "@", with: "")
        guard !cleaned.isEmpty else { return }

        searchTask = Task {
            if !immediate {
                try? await Task.sleep(for: .milliseconds(260))
                if Task.isCancelled { return }
            }
            isSearching = true
            defer {
                isSearching = false
                hasSearched = true
            }
            var found: [SocialUser] = []
            if let exact = try? await appState.api.lookupUserByUsername(token: appState.token, username: cleaned) {
                found.append(exact)
            }
            if cleaned.count >= 2, let list = try? await appState.api.searchUsers(token: appState.token, query: cleaned) {
                for item in list where !found.contains(where: { $0.id == item.id }) {
                    found.append(item)
                }
            }
            if !Task.isCancelled {
                results = found
            }
        }
    }

    private func sendRequest(_ user: SocialUser) async {
        busyUserId = user.id
        defer { busyUserId = nil }
        do {
            try await appState.api.sendFriendRequest(token: appState.token, userId: user.id)
            Haptics.success()
            appState.showToast("已向 @\(user.username) 发送好友申请", icon: "person.badge.plus")
            await appState.refreshContacts()
            triggerSearch(immediate: true)
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func cancelOutgoing(_ user: SocialUser) async {
        busyUserId = user.id
        defer { busyUserId = nil }
        do {
            try await appState.api.cancelFriendRequest(token: appState.token, userId: user.id)
            Haptics.light()
            appState.showToast("已撤回好友申请")
            await appState.refreshContacts()
            triggerSearch(immediate: true)
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func acceptIncoming(_ user: SocialUser) async {
        busyUserId = user.id
        defer { busyUserId = nil }
        do {
            try await appState.api.respondFriendRequest(token: appState.token, userId: user.id, accept: true)
            Haptics.success()
            appState.showToast("已添加 @\(user.username) 为好友", icon: "checkmark.circle.fill", tint: .green)
            await appState.refreshContacts()
            triggerSearch(immediate: true)
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func unblock(_ user: SocialUser) async {
        busyUserId = user.id
        defer { busyUserId = nil }
        do {
            try await appState.api.unblockUser(token: appState.token, userId: user.id)
            Haptics.success()
            appState.showToast("已解除拉黑")
            triggerSearch(immediate: true)
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func openDirect(_ user: SocialUser) async {
        Haptics.light()
        do {
            let roomId = try await appState.api.openDirectChat(token: appState.token, userId: user.id)
            await appState.refreshConversations()
            dismiss()
            appState.openChat(roomId: roomId)
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }
}
