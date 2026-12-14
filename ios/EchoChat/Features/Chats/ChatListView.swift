import SwiftUI

struct ChatListView: View {
    @Environment(AppState.self) private var appState
    @State private var searchText = ""
    @State private var filter: ChatFilter = .all
    @State private var showArchived = false
    @State private var activeNewChatTab: NewChatSheet.Tab?
    @State private var showAddContactSheet = false
    @State private var showJoinGroupSheet = false

    enum ChatFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case unread = "未读"
        case groups = "群组"
        case direct = "私聊"

        var id: String { rawValue }
    }

    private var activeConversations: [ConversationSummary] {
        appState.conversations.filter { showArchived ? $0.preferences.isArchived : !$0.preferences.isArchived }
    }

    private var filteredConversations: [ConversationSummary] {
        let byFilter = activeConversations.filter { conv in
            switch filter {
            case .all: true
            case .unread: conv.unreadCount > 0
            case .groups: !conv.isDirect
            case .direct: conv.isDirect
            }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return byFilter }
        return byFilter.filter { conv in
            conv.displayTitle.lowercased().contains(q)
                || (conv.peer?.username.lowercased().contains(q) ?? false)
                || (conv.lastMessage?.previewText.lowercased().contains(q) ?? false)
        }
    }

    private var archivedCount: Int {
        appState.conversations.filter(\.preferences.isArchived).count
    }

    private var unreadConversationsCount: Int {
        appState.conversations.filter { !$0.preferences.isArchived && $0.unreadCount > 0 }.count
    }

    var body: some View {
        List {
            if !showArchived && !appState.conversations.isEmpty {
                filterBar
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 6, trailing: 16))
                    .listRowSeparator(.hidden)
            }

            if !showArchived && filter == .all && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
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

            if !showArchived && filter == .all && archivedCount > 0 && searchText.isEmpty {
                Button {
                    Haptics.selection()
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
                ForEach(0..<6, id: \.self) { _ in
                    ConversationSkeletonRow()
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        .listRowSeparator(.hidden)
                }
            } else if filteredConversations.isEmpty {
                ContentUnavailableView(
                    emptyTitle,
                    systemImage: showArchived ? "archivebox" : (filter == .unread ? "checkmark.circle" : "bubble.left.and.bubble.right"),
                    description: Text(emptyDescription)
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
                            draftText: appState.draftsByRoomId[conv.roomId],
                            currentUserId: appState.currentUser?.id ?? "",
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

                        if conv.unreadCount > 0 {
                            Button {
                                Haptics.light()
                                appState.markConversationReadLocally(conv.roomId)
                            } label: {
                                Label("标为已读", systemImage: "envelope.open.fill")
                            }
                            .tint(.blue)
                        }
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
                        if conv.unreadCount > 0 {
                            Button {
                                Haptics.light()
                                appState.markConversationReadLocally(conv.roomId)
                            } label: {
                                Label("标为已读", systemImage: "envelope.open")
                            }
                        }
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
                        Haptics.selection()
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) {
                            showArchived = false
                        }
                    }
                }
            }

            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        Haptics.light()
                        activeNewChatTab = .direct
                    } label: {
                        Label("发起私聊", systemImage: "bubble.right")
                    }

                    Button {
                        Haptics.light()
                        activeNewChatTab = .group
                    } label: {
                        Label("新建群组", systemImage: "person.2.badge.plus")
                    }

                    Button {
                        Haptics.light()
                        showAddContactSheet = true
                    } label: {
                        Label("添加联系人", systemImage: "person.badge.plus")
                    }

                    Divider()

                    Button {
                        Haptics.light()
                        showJoinGroupSheet = true
                    } label: {
                        Label("加入群组 / 发现公开群", systemImage: "link.badge.plus")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                }
                .accessibilityLabel("新建与添加")
            }
        }
        .sheet(item: Binding(
            get: { activeNewChatTab.map { NewChatTabBox(tab: $0) } },
            set: { if $0 == nil { activeNewChatTab = nil } }
        )) { box in
            NewChatSheet(initialTab: box.tab)
        }
        .sheet(isPresented: $showAddContactSheet) {
            AddContactSheet()
        }
        .sheet(isPresented: $showJoinGroupSheet) {
            JoinGroupSheet()
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ChatFilter.allCases) { item in
                    let isSelected = filter == item
                    Button {
                        Haptics.selection()
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.88)) {
                            filter = item
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(item.rawValue)
                                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                            if item == .unread && unreadConversationsCount > 0 {
                                Text("\(unreadConversationsCount)")
                                    .font(.caption2.weight(.bold))
                                    .monospacedDigit()
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(isSelected ? Color.white.opacity(0.28) : appState.accent.color.opacity(0.16), in: Capsule())
                            }
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .foregroundStyle(isSelected ? .white : .primary)
                        .background(
                            isSelected ? appState.accent.color : Color(UIColor.secondarySystemBackground),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(TactilePressButtonStyle(scale: 0.95))
                }
            }
        }
    }

    private var emptyTitle: String {
        if showArchived { return "暂无已归档对话" }
        if !searchText.isEmpty { return "未找到匹配的对话" }
        switch filter {
        case .all: return "暂无对话"
        case .unread: return "所有消息均已阅读"
        case .groups: return "还没有加入任何群组"
        case .direct: return "还没有私聊对话"
        }
    }

    private var emptyDescription: String {
        if !searchText.isEmpty { return "尝试搜索其他名称或用户名" }
        if filter == .unread { return "目前没有未读会话，很清爽" }
        return "点击右上角新建群组或发起私聊"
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
            appState.showToast(prefs.isPinned ? "已置顶对话" : "已取消置顶", icon: "pin.fill")
        } catch {
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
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
            appState.showToast(prefs.isMuted ? "已开启免打扰" : "已恢复消息提醒", icon: prefs.isMuted ? "bell.slash.fill" : "bell.fill")
        } catch {
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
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
            appState.showToast(prefs.isArchived ? "已归档对话" : "已移出归档", icon: "archivebox.fill")
        } catch {
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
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

private struct NewChatTabBox: Identifiable {
    let tab: NewChatSheet.Tab
    var id: Int { tab.rawValue }
}

private struct ConversationSkeletonRow: View {
    var body: some View {
        HStack(spacing: 13) {
            Circle()
                .fill(Color(UIColor.secondarySystemFill))
                .frame(width: 54, height: 54)
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color(UIColor.secondarySystemFill))
                    .frame(width: 130, height: 14)
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color(UIColor.secondarySystemFill))
                    .frame(height: 12)
            }
        }
        .shimmering()
    }
}
