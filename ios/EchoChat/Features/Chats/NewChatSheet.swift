import SwiftUI

struct NewChatSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    enum Tab: Int, CaseIterable {
        case direct
        case group

        var title: String {
            switch self {
            case .direct: "发起私聊"
            case .group: "新建群组"
            }
        }
    }

    @State private var tab: Tab = .direct
    @State private var searchQuery = ""
    @State private var searchResults: [SocialUser] = []
    @State private var isSearching = false

    @State private var groupTitle = ""
    @State private var groupDescription = ""
    @State private var selectedUsernames: Set<String> = []
    @State private var isCreating = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("类型", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { t in
                        Text(t.title).tag(t)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if tab == .direct {
                    directChatBody
                } else {
                    newGroupBody
                }
            }
            .navigationTitle(tab.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                if tab == .group {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("创建") {
                            Task { await createGroup() }
                        }
                        .fontWeight(.semibold)
                        .disabled(groupTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isCreating)
                    }
                }
            }
        }
    }

    private var directChatBody: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索 @用户名 或昵称", text: $searchQuery)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { Task { await runSearch() } }
                    if isSearching {
                        ProgressView().scaleEffect(0.8)
                    }
                }
            }
            .onChange(of: searchQuery) { _, newValue in
                if newValue.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 {
                    Task { await runSearch() }
                } else {
                    searchResults = []
                }
            }

            if !searchResults.isEmpty {
                Section("搜索结果") {
                    ForEach(searchResults) { user in
                        userDirectRow(user)
                    }
                }
            }

            if !appState.friends.isEmpty {
                Section("我的好友") {
                    ForEach(appState.friends) { user in
                        userDirectRow(user)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func userDirectRow(_ user: SocialUser) -> some View {
        Button {
            Task { await openDirect(with: user) }
        } label: {
            HStack(spacing: 12) {
                AvatarView(
                    title: user.effectiveName,
                    avatarEmoji: user.avatarEmoji,
                    seed: user.id,
                    size: 42,
                    isOnline: appState.userStatuses[user.id]?.isOnline ?? false
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(user.effectiveName)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text("@\(user.username)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "bubble.right.fill")
                    .font(.subheadline)
                    .foregroundStyle(appState.accent.color)
            }
        }
    }

    private var newGroupBody: some View {
        Form {
            Section("群组信息") {
                TextField("群组名称（必填）", text: $groupTitle)
                TextField("群简介（选填）", text: $groupDescription)
            }

            if !appState.friends.isEmpty {
                Section("邀请初始成员（\(selectedUsernames.count)）") {
                    ForEach(appState.friends) { friend in
                        let selected = selectedUsernames.contains(friend.username)
                        Button {
                            Haptics.selection()
                            if selected {
                                selectedUsernames.remove(friend.username)
                            } else {
                                selectedUsernames.insert(friend.username)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                AvatarView(
                                    title: friend.effectiveName,
                                    avatarEmoji: friend.avatarEmoji,
                                    seed: friend.id,
                                    size: 38
                                )
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(friend.effectiveName)
                                        .foregroundStyle(.primary)
                                    Text("@\(friend.username)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(selected ? appState.accent.color : Color(UIColor.tertiaryLabel))
                            }
                        }
                    }
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                        .font(.footnote)
                }
            }
        }
    }

    private func runSearch() async {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearching = true
        defer { isSearching = false }
        searchResults = (try? await appState.api.searchUsers(token: appState.token, query: q)) ?? []
    }

    private func openDirect(with user: SocialUser) async {
        Haptics.light()
        do {
            let roomId = try await appState.api.openDirectChat(token: appState.token, userId: user.id)
            await appState.refreshConversations()
            dismiss()
            appState.openChat(roomId: roomId)
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription)
        }
    }

    private func createGroup() async {
        let title = groupTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        isCreating = true
        errorMessage = nil
        defer { isCreating = false }
        do {
            let created = try await appState.api.createGroup(
                token: appState.token,
                title: title,
                description: groupDescription.trimmingCharacters(in: .whitespacesAndNewlines),
                memberUsernames: Array(selectedUsernames)
            )
            Haptics.success()
            await appState.refreshConversations()
            dismiss()
            appState.openChat(roomId: created.id)
        } catch {
            Haptics.error()
            errorMessage = error.localizedDescription
        }
    }
}
