import SwiftUI

struct ContactsView: View {
    @Environment(AppState.self) private var appState

    @State private var searchText = ""
    @State private var remoteResults: [SocialUser] = []
    @State private var isSearchingRemote = false
    @State private var pendingActionUserId: String?

    @State private var showAddContact = false
    @State private var showRequests = false
    @State private var showNewGroup = false
    @State private var remarkTarget: SocialUser?
    @State private var remarkInput = ""
    @State private var removeFriendTarget: SocialUser?

    private var filteredFriends: [SocialUser] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = q.isEmpty ? appState.friends : appState.friends.filter {
            $0.effectiveName.lowercased().contains(q) || $0.username.lowercased().contains(q)
        }
        return base.sorted { a, b in
            let aOn = appState.userStatuses[a.id]?.isOnline ?? false
            let bOn = appState.userStatuses[b.id]?.isOnline ?? false
            if aOn != bOn { return aOn }
            return a.effectiveName.localizedCaseInsensitiveCompare(b.effectiveName) == .orderedAscending
        }
    }

    private var onlineFriendsCount: Int {
        appState.friends.filter { appState.userStatuses[$0.id]?.isOnline == true }.count
    }

    var body: some View {
        List {
            if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Section {
                    Button {
                        Haptics.light()
                        showAddContact = true
                    } label: {
                        HStack(spacing: 13) {
                            iconBadge(systemName: "person.badge.plus", color: appState.accent.color)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("添加联系人")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("通过 @用户名 搜索好友或分享我的名片")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 2)
                    }
                    .tint(.primary)

                    Button {
                        Haptics.light()
                        showRequests = true
                    } label: {
                        HStack(spacing: 13) {
                            iconBadge(systemName: "person.crop.circle.badge.clock", color: .orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("新的朋友与邀请")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(requestsSubtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if appState.pendingSocialCount > 0 {
                                Text("\(appState.pendingSocialCount)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .frame(minWidth: 21, minHeight: 21)
                                    .background(Color.red, in: Capsule())
                            }
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 2)
                    }
                    .tint(.primary)

                    Button {
                        Haptics.light()
                        showNewGroup = true
                    } label: {
                        HStack(spacing: 13) {
                            iconBadge(systemName: "person.2.badge.plus", color: .green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("新建群组")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("创建私密或公开群聊，支持一键防泄露锁群")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 2)
                    }
                    .tint(.primary)
                }
            }

            if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Section("全站搜索结果") {
                    if isSearchingRemote {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    } else if remoteResults.isEmpty {
                        Text("未找到匹配的 @用户名")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(remoteResults) { user in
                            remoteUserRow(user)
                        }
                    }
                }
            }

            Section(header: Text(onlineFriendsCount > 0 && searchText.isEmpty ? "我的好友（\(filteredFriends.count) · \(onlineFriendsCount) 人在线）" : "我的好友（\(filteredFriends.count)）")) {
                if filteredFriends.isEmpty {
                    VStack(spacing: 12) {
                        ContentUnavailableView(
                            searchText.isEmpty ? "还没有好友" : "无匹配好友",
                            systemImage: "person.2",
                            description: Text("点击下方按钮或右上角「+」通过 @用户名 添加好友")
                        )
                        if searchText.isEmpty {
                            Button {
                                Haptics.light()
                                showAddContact = true
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "person.badge.plus")
                                    Text("添加联系人")
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 22)
                                .padding(.vertical, 11)
                                .background(appState.accent.color, in: Capsule())
                            }
                            .buttonStyle(TactilePressButtonStyle(scale: 0.96))
                            .padding(.bottom, 12)
                        }
                    }
                    .listRowSeparator(.hidden)
                } else {
                    ForEach(filteredFriends) { friend in
                        friendRow(friend)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("联系人")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $searchText, prompt: "搜索好友或 @用户名 添加")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Haptics.light()
                    showAddContact = true
                } label: {
                    Image(systemName: "person.badge.plus")
                        .font(.body.weight(.semibold))
                }
                .accessibilityLabel("添加联系人")
            }
        }
        .onChange(of: searchText) { _, value in
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= 2 {
                Task { await searchRemote(query: trimmed) }
            } else {
                remoteResults = []
            }
        }
        .refreshable {
            Haptics.light()
            await appState.refreshContacts()
        }
        .sheet(isPresented: $showAddContact) {
            AddContactSheet()
        }
        .sheet(isPresented: $showRequests) {
            FriendRequestsSheet()
        }
        .sheet(isPresented: $showNewGroup) {
            NewChatSheet(initialTab: .group)
        }
        .alert("设置好友备注", isPresented: Binding(
            get: { remarkTarget != nil },
            set: { if !$0 { remarkTarget = nil } }
        )) {
            TextField("输入备注名（留空恢复原名）", text: $remarkInput)
            Button("取消", role: .cancel) { remarkTarget = nil }
            Button("保存") {
                if let target = remarkTarget {
                    Task { await saveRemark(target, remark: remarkInput) }
                }
                remarkTarget = nil
            }
        }
        .alert("删除好友", isPresented: Binding(
            get: { removeFriendTarget != nil },
            set: { if !$0 { removeFriendTarget = nil } }
        )) {
            Button("取消", role: .cancel) { removeFriendTarget = nil }
            Button("确认删除", role: .destructive) {
                if let target = removeFriendTarget {
                    Task { await deleteFriend(target) }
                }
                removeFriendTarget = nil
            }
        } message: {
            Text("确定将「\(removeFriendTarget?.effectiveName ?? "")」从好友列表中移除吗？")
        }
    }

    private var requestsSubtitle: String {
        if appState.pendingSocialCount > 0 {
            return "\(appState.pendingSocialCount) 条待处理的好友申请或群邀请"
        }
        if !appState.outgoingFriendRequests.isEmpty {
            return "\(appState.outgoingFriendRequests.count) 条发出的申请等待对方同意"
        }
        return "查看收到的好友申请、已发出的申请与群邀请"
    }

    private func iconBadge(systemName: String, color: Color) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(color.gradient)
            .frame(width: 38, height: 38)
            .overlay {
                Image(systemName: systemName)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
            }
    }

    private func friendRow(_ friend: SocialUser) -> some View {
        let status = appState.userStatuses[friend.id]
        return Button {
            Task { await startDirectChat(with: friend) }
        } label: {
            HStack(spacing: 13) {
                AvatarView(
                    title: friend.effectiveName,
                    avatarEmoji: friend.avatarEmoji,
                    seed: friend.id,
                    size: 46,
                    isOnline: status?.isOnline ?? false
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(friend.effectiveName)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(status?.localizedText.isEmpty == false ? status!.localizedText : "@\(friend.username)")
                        .font(.caption)
                        .foregroundStyle(status?.isOnline == true ? Color.green : Color.secondary)
                }
                Spacer()
                Image(systemName: "bubble.right.fill")
                    .font(.subheadline)
                    .foregroundStyle(appState.accent.color.opacity(0.85))
            }
            .padding(.vertical, 2)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                removeFriendTarget = friend
            } label: {
                Label("删除", systemImage: "person.badge.minus")
            }

            Button {
                remarkInput = friend.remark
                remarkTarget = friend
            } label: {
                Label("备注", systemImage: "pencil")
            }
            .tint(.blue)
        }
        .contextMenu {
            Button {
                Task { await startDirectChat(with: friend) }
            } label: {
                Label("发起私聊", systemImage: "bubble.right")
            }
            Button {
                remarkInput = friend.remark
                remarkTarget = friend
            } label: {
                Label("设置备注名", systemImage: "pencil")
            }
            Button {
                UIPasteboard.general.string = "@\(friend.username)"
                Haptics.light()
                appState.showToast("已复制 @\(friend.username)", icon: "doc.on.doc.fill")
            } label: {
                Label("复制用户名", systemImage: "doc.on.doc")
            }
            Divider()
            Button(role: .destructive) {
                Task { await blockFriend(friend) }
            } label: {
                Label("拉黑用户", systemImage: "hand.raised")
            }
            Button(role: .destructive) {
                removeFriendTarget = friend
            } label: {
                Label("删除好友", systemImage: "trash")
            }
        }
    }

    private func remoteUserRow(_ user: SocialUser) -> some View {
        HStack(spacing: 12) {
            AvatarView(
                title: user.effectiveName,
                avatarEmoji: user.avatarEmoji,
                seed: user.id,
                size: 42
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(user.effectiveName)
                    .font(.body.weight(.medium))
                Text("@\(user.username)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()

            switch user.relationship {
            case "friend":
                Button("发消息") {
                    Task { await startDirectChat(with: user) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            case "outgoing":
                Text("已申请")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            case "incoming":
                Button("同意") {
                    Task { await respondRequest(userId: user.id, accept: true) }
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.small)
            default:
                Button("加好友") {
                    Task { await addFriend(user) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(pendingActionUserId == user.id)
            }
        }
    }

    private func searchRemote(query: String) async {
        isSearchingRemote = true
        defer { isSearchingRemote = false }
        let clean = query.replacingOccurrences(of: "@", with: "")
        var found: [SocialUser] = []
        if let exact = try? await appState.api.lookupUserByUsername(token: appState.token, username: clean) {
            found.append(exact)
        }
        if let list = try? await appState.api.searchUsers(token: appState.token, query: clean) {
            for item in list where !found.contains(where: { $0.id == item.id }) {
                found.append(item)
            }
        }
        remoteResults = found
    }

    private func addFriend(_ user: SocialUser) async {
        pendingActionUserId = user.id
        defer { pendingActionUserId = nil }
        do {
            try await appState.api.sendFriendRequest(token: appState.token, userId: user.id)
            Haptics.success()
            appState.showToast("已向 @\(user.username) 发送好友申请", icon: "person.badge.plus")
            await appState.refreshContacts()
            await searchRemote(query: searchText)
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func respondRequest(userId: String, accept: Bool) async {
        do {
            try await appState.api.respondFriendRequest(token: appState.token, userId: userId, accept: accept)
            Haptics.success()
            appState.showToast(accept ? "已同意好友申请" : "已拒绝申请")
            await appState.refreshContacts()
            await searchRemote(query: searchText)
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func saveRemark(_ friend: SocialUser, remark: String) async {
        do {
            try await appState.api.setFriendRemark(
                token: appState.token,
                userId: friend.id,
                remark: remark.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            Haptics.success()
            appState.showToast("备注已更新")
            await appState.refreshContacts()
            await appState.refreshConversations()
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func deleteFriend(_ friend: SocialUser) async {
        do {
            try await appState.api.removeFriend(token: appState.token, userId: friend.id)
            Haptics.light()
            appState.showToast("已删除好友")
            await appState.refreshContacts()
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func blockFriend(_ friend: SocialUser) async {
        do {
            try await appState.api.blockUser(token: appState.token, userId: friend.id)
            Haptics.warning()
            appState.showToast("已拉黑 @\(friend.username)", icon: "hand.raised.fill", tint: .orange)
            await appState.refreshContacts()
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func startDirectChat(with user: SocialUser) async {
        Haptics.light()
        do {
            let roomId = try await appState.api.openDirectChat(token: appState.token, userId: user.id)
            await appState.refreshConversations()
            appState.openChat(roomId: roomId)
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }
}
