import SwiftUI

struct ChatListView: View {
    @Environment(AppState.self) private var appState
    @State private var searchText = ""
    @State private var showArchived = false
    @State private var showNewChatSheet = false

    private var filteredConversations: [ConversationSummary] {
        let base = appState.conversations.filter { conv in
            showArchived ? conv.preferences.isArchived : !conv.preferences.isArchived
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { conv in
            conv.displayTitle.lowercased().contains(q)
                || (conv.peer?.username.lowercased().contains(q) ?? false)
                || (conv.lastMessage?.previewText.lowercased().contains(q) ?? false)
        }
    }

    private var archivedCount: Int {
        appState.conversations.filter(\.preferences.isArchived).count
    }

    var body: some View {
        List {
            if !showArchived && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                NavigationLink(value: SavedMessagesRoute()) {
                    HStack(spacing: 13) {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [appState.accent.color, appState.accent.color.opacity(0.72)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 54, height: 54)
                            .overlay {
                                Image(systemName: "bookmark.fill")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(.white)
                            }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("收藏夹")
                                .font(.system(size: 16.5, weight: .semibold))
                            Text("云端备忘、已收藏的图片与消息")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            }

            if !showArchived && archivedCount > 0 && searchText.isEmpty {
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) {
                        showArchived = true
                    }
                } label: {
                    HStack(spacing: 13) {
                        Circle()
                            .fill(Color(UIColor.systemGray4))
                            .frame(width: 44, height: 44)
                            .overlay {
                                Image(systemName: "archivebox.fill")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.white)
                            }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("已归档对话")
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                            Text("\(archivedCount) 个对话")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 3)
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            }

            if appState.isLoadingChats && filteredConversations.isEmpty {
                HStack {
                    Spacer()
                    ProgressView("正在同步消息…")
                        .padding(.vertical, 40)
                    Spacer()
                }
                .listRowSeparator(.hidden)
            } else if filteredConversations.isEmpty {
                ContentUnavailableView(
                    showArchived ? "暂无已归档对话" : (searchText.isEmpty ? "暂无对话" : "未找到匹配的对话"),
                    systemImage: showArchived ? "archivebox" : "bubble.left.and.bubble.right",
                    description: Text(searchText.isEmpty ? "点击右上角新建群组或发起私聊" : "尝试搜索其他名称或用户名")
                )
                .listRowSeparator(.hidden)
                .padding(.top, 36)
            } else {
                ForEach(filteredConversations) { conv in
                    let isPeerOnline = conv.peer.flatMap { appState.userStatuses[$0.id]?.isOnline } ?? false
                    NavigationLink(value: conv.roomId) {
                        ConversationRowView(
                            conversation: conv,
                            isOnline: isPeerOnline,
                            accentColor: appState.accent.color
                        )
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button {
                            Task { await togglePin(conv) }
                        } label: {
                            Label(conv.preferences.isPinned ? "取消置顶" : "置顶", systemImage: conv.preferences.isPinned ? "pin.slash.fill" : "pin.fill")
                        }
                        .tint(appState.accent.color)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button {
                            Task { await toggleArchive(conv) }
                        } label: {
                            Label(conv.preferences.isArchived ? "取消归档" : "归档", systemImage: conv.preferences.isArchived ? "tray.and.arrow.up.fill" : "archivebox.fill")
                        }
                        .tint(.gray)

                        Button {
                            Task { await toggleMute(conv) }
                        } label: {
                            Label(conv.preferences.isMuted ? "取消静音" : "静音", systemImage: conv.preferences.isMuted ? "bell.fill" : "bell.slash.fill")
                        }
                        .tint(.orange)
                    }
                    .contextMenu {
                        Button {
                            Task { await togglePin(conv) }
                        } label: {
                            Label(conv.preferences.isPinned ? "取消置顶" : "置顶对话", systemImage: conv.preferences.isPinned ? "pin.slash" : "pin")
                        }
                        Button {
                            Task { await toggleMute(conv) }
                        } label: {
                            Label(conv.preferences.isMuted ? "开启提醒" : "消息免打扰", systemImage: conv.preferences.isMuted ? "bell" : "bell.slash")
                        }
                        Button {
                            Task { await toggleArchive(conv) }
                        } label: {
                            Label(conv.preferences.isArchived ? "移出归档" : "归档对话", systemImage: "archivebox")
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(showArchived ? "已归档" : "消息")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "搜索对话或消息")
        .refreshable {
            Haptics.light()
            await appState.refreshConversations()
            await appState.refreshContacts()
        }
        .toolbar {
            if showArchived {
                ToolbarItem(placement: .topBarLeading) {
                    Button("返回") {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) {
                            showArchived = false
                        }
                    }
                }
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Haptics.light()
                    showNewChatSheet = true
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.body.weight(.semibold))
                }
                .accessibilityLabel("新建对话")
            }
        }
        .sheet(isPresented: $showNewChatSheet) {
            NewChatSheet()
        }
    }

    private func togglePin(_ conv: ConversationSummary) async {
        Haptics.light()
        do {
            let prefs = try await appState.api.updateConversationPreferences(
                token: appState.token,
                chatId: conv.roomId,
                isPinned: !conv.preferences.isPinned
            )
            applyPrefs(prefs, for: conv.roomId)
        } catch {
            appState.showToast(error.localizedDescription)
        }
    }

    private func toggleMute(_ conv: ConversationSummary) async {
        Haptics.light()
        do {
            let nextLevel = conv.preferences.isMuted ? "all" : "none"
            let prefs = try await appState.api.updateConversationPreferences(
                token: appState.token,
                chatId: conv.roomId,
                notificationLevel: nextLevel
            )
            applyPrefs(prefs, for: conv.roomId)
        } catch {
            appState.showToast(error.localizedDescription)
        }
    }

    private func toggleArchive(_ conv: ConversationSummary) async {
        Haptics.light()
        do {
            let prefs = try await appState.api.updateConversationPreferences(
                token: appState.token,
                chatId: conv.roomId,
                isArchived: !conv.preferences.isArchived
            )
            applyPrefs(prefs, for: conv.roomId)
        } catch {
            appState.showToast(error.localizedDescription)
        }
    }

    private func applyPrefs(_ prefs: ConversationPreferences, for roomId: String) {
        if let idx = appState.conversations.firstIndex(where: { $0.roomId == roomId }) {
            appState.conversations[idx].preferences = prefs
            appState.conversations = appState.sortConversations(appState.conversations)
            appState.syncAppBadge()
        }
    }
}
