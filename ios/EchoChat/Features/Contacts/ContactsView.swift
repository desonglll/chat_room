import SwiftUI

struct ContactsView: View {
    @Environment(AppState.self) private var appState
    @State private var searchText = ""
    @State private var remoteResults: [SocialUser] = []
    @State private var isSearchingRemote = false
    @State private var pendingActionUserId: String?

    private var filteredFriends: [SocialUser] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return appState.friends }
        return appState.friends.filter {
            $0.effectiveName.lowercased().contains(q) || $0.username.lowercased().contains(q)
        }
    }

    var body: some View {
        List {
            if !appState.friendRequests.isEmpty && searchText.isEmpty {
                Section("好友申请（\(appState.friendRequests.count)）") {
                    ForEach(appState.friendRequests) { req in
                        HStack(spacing: 12) {
                            AvatarView(
                                title: req.user.effectiveName,
                                avatarEmoji: req.user.avatarEmoji,
                                seed: req.user.id,
                                size: 44
                            )
                            VStack(alignment: .leading, spacing: 2) {
                                Text(req.user.effectiveName)
                                    .font(.body.weight(.semibold))
                                Text("@\(req.user.username)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()

                            Button("拒绝") {
                                Task { await respondRequest(userId: req.user.id, accept: false) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("同意") {
                                Task { await respondRequest(userId: req.user.id, accept: true) }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Section("搜索全站用户") {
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

            Section("我的好友（\(filteredFriends.count)）") {
                if filteredFriends.isEmpty {
                    ContentUnavailableView(
                        searchText.isEmpty ? "还没有好友" : "无匹配好友",
                        systemImage: "person.2",
                        description: Text("在顶部搜索框输入 @用户名 即可添加好友或直接发消息")
                    )
                    .listRowSeparator(.hidden)
                } else {
                    ForEach(filteredFriends) { friend in
                        let status = appState.userStatuses[friend.id]
                        Button {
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
                                Image(systemName: "bubble.right")
                                    .foregroundStyle(appState.accent.color)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("联系人")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $searchText, prompt: "搜索好友或 @用户名 添加")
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

            if user.relationship == "friend" {
                Button("发消息") {
                    Task { await startDirectChat(with: user) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else if user.relationship == "outgoing_request" {
                Text("已申请")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            } else {
                Button("加好友") {
                    Task { await addFriend(user) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(pendingActionUserId == user.id)
            }
        }
    }

    private func searchRemote(query: String) async {
        isSearchingRemote = true
        defer { isSearchingRemote = false }
        let clean = query.replacingOccurrences(of: "@", with: "")
        remoteResults = (try? await appState.api.searchUsers(token: appState.token, query: clean)) ?? []
    }

    private func addFriend(_ user: SocialUser) async {
        pendingActionUserId = user.id
        defer { pendingActionUserId = nil }
        do {
            try await appState.api.sendFriendRequest(token: appState.token, userId: user.id)
            Haptics.success()
            appState.showToast("已向 @\(user.username) 发送好友申请")
            await searchRemote(query: searchText)
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription)
        }
    }

    private func respondRequest(userId: String, accept: Bool) async {
        do {
            try await appState.api.respondFriendRequest(token: appState.token, userId: userId, accept: accept)
            Haptics.success()
            appState.showToast(accept ? "已同意好友申请" : "已拒绝申请")
            await appState.refreshContacts()
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription)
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
            appState.showToast(error.localizedDescription)
        }
    }
}
