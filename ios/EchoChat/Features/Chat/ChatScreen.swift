import SwiftUI

struct PhotoGallerySelection: Identifiable {
    let id = UUID()
    let items: [PhotoViewerItem]
    let initialIndex: Int
}

struct ChatScreen: View {
    let roomId: String

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var viewModel: ChatViewModel
    @State private var showChatInfo = false
    @State private var showAIAnalyst = false
    @State private var showRoomPresence = false
    @State private var showLockAlert = false
    @State private var activeGallery: PhotoGallerySelection?
    @State private var forwardingMessage: ChatMessage?
    @State private var failedActionMessage: ChatMessage?
    @State private var readReceiptsMessage: ChatMessage?
    @State private var downloadedShareFile: DownloadedFileWrapper?
    @State private var pendingJumpMessageId: String?
    @State private var isComposerFocused = false
    @State private var keyboard = KeyboardSyncObserver()
    @State private var paginationArmed = false

    init(roomId: String) {
        self.roomId = roomId
        self._viewModel = State(initialValue: ChatViewModel(roomId: roomId))
    }

    var body: some View {
        ZStack {
            ChatCanvasBackground(accentColor: appState.accent.color)

            if viewModel.isLocked {
                lockedOverlay
            } else {
                VStack(spacing: 0) {
                    ZStack(alignment: .top) {
                        ChatTimelineView(
                            viewModel: viewModel,
                            currentUserId: appState.currentUser?.id ?? "",
                            accentColor: appState.accent.color,
                            keyboard: keyboard,
                            paginationArmed: $paginationArmed,
                            pendingJumpMessageId: $pendingJumpMessageId,
                            onReply: { msg in
                                viewModel.beginReply(to: msg)
                                isComposerFocused = true
                            },
                            onEdit: { msg in
                                viewModel.beginEdit(msg)
                                isComposerFocused = true
                            },
                            onForward: { forwardingMessage = $0 },
                            onViewReadReceipts: { readReceiptsMessage = $0 },
                            onTapFailed: { failedActionMessage = $0 },
                            onOpenPhoto: { photo in
                                let allPhotos = viewModel.photoGalleryItems
                                if let idx = allPhotos.firstIndex(where: { $0.id == photo.id }) {
                                    activeGallery = PhotoGallerySelection(items: allPhotos, initialIndex: idx)
                                } else {
                                    activeGallery = PhotoGallerySelection(items: [photo], initialIndex: 0)
                                }
                            },
                            onDownloadFile: { att in
                                Task { await downloadAndShareFile(att) }
                            }
                        )

                        VStack(spacing: 0) {
                            if viewModel.isSearchPresented {
                                searchBarOverlay
                            }
                            if let pin = viewModel.currentPin {
                                pinnedBanner(pin)
                            }
                            if let insight = viewModel.activeInsights.first {
                                proactiveInsightBanner(insight)
                            }
                        }
                    }

                    NativeChatComposer(
                        viewModel: viewModel,
                        accentColor: appState.accent.color,
                        isInputFocused: $isComposerFocused,
                        keyboardHeightHint: keyboard.lastKeyboardHeight
                    )
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                ChatNavigationTitleView(
                    viewModel: viewModel,
                    accentColor: appState.accent.color,
                    onTap: {
                        Haptics.light()
                        showChatInfo = true
                    }
                )
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                if !viewModel.isDirect && (viewModel.canLockGroup || viewModel.canUnlockGroup) {
                    Button {
                        Haptics.medium()
                        showLockAlert = true
                    } label: {
                        Image(systemName: viewModel.isLocked ? "lock.shield.fill" : "lock.shield")
                            .foregroundStyle(viewModel.isLocked ? .orange : appState.accent.color)
                    }
                    .accessibilityLabel(viewModel.isLocked ? "解除群组锁定" : "一键锁定群组")
                }

                if !viewModel.isLocked {
                    Button {
                        Haptics.light()
                        showRoomPresence = true
                    } label: {
                        Image(systemName: "person.2.wave.2")
                            .foregroundStyle(viewModel.isPeerOnline || viewModel.onlineMembersCount > 0 ? .green : appState.accent.color)
                    }
                    .accessibilityLabel("实时在线成员与活跃时间")

                    Button {
                        Haptics.light()
                        showAIAnalyst = true
                    } label: {
                        Image(systemName: "sparkles")
                            .foregroundStyle(appState.accent.color)
                    }
                    .accessibilityLabel("AI 会话分析与问答")

                    Button {
                        Haptics.light()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) {
                            viewModel.isSearchPresented.toggle()
                        }
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel("搜索聊天记录")
                }
            }
        }
        .task {
            await viewModel.start()
            await viewModel.loadActiveInsights()
        }
        .onAppear {
            Task { await viewModel.start() }
        }
        .onDisappear {
            viewModel.stop()
        }
        .sheet(isPresented: $showChatInfo) {
            ChatInfoSheet(viewModel: viewModel) {
                dismiss()
            }
        }
        .sheet(isPresented: $showAIAnalyst) {
            AIAnalystSheet(viewModel: viewModel, accentColor: appState.accent.color) { messageId in
                pendingJumpMessageId = messageId
            }
        }
        .sheet(isPresented: $showRoomPresence) {
            RoomPresenceSheet(viewModel: viewModel, accentColor: appState.accent.color)
        }
        .sheet(item: $forwardingMessage) { msg in
            ForwardSheet(message: msg)
        }
        .sheet(item: $readReceiptsMessage) { msg in
            ReadReceiptsSheet(
                viewModel: viewModel,
                message: msg,
                accentColor: appState.accent.color
            )
        }
        .sheet(item: $downloadedShareFile) { file in
            ActivityShareSheet(items: [file.url])
                .ignoresSafeArea()
        }
        .fullScreenCover(item: $activeGallery) { selection in
            PhotoViewer(items: selection.items, initialIndex: selection.initialIndex)
        }
        .confirmationDialog("消息发送失败", isPresented: Binding(
            get: { failedActionMessage != nil },
            set: { if !$0 { failedActionMessage = nil } }
        ), titleVisibility: .visible) {
            if let failed = failedActionMessage {
                Button("重新发送") {
                    viewModel.retryFailedMessage(failed)
                    failedActionMessage = nil
                }
                Button("删除消息", role: .destructive) {
                    viewModel.deleteFailedMessage(failed)
                    failedActionMessage = nil
                }
            }
            Button("取消", role: .cancel) { failedActionMessage = nil }
        }
        .alert(viewModel.isLocked ? "确认解除群组锁定？" : "一键锁定群组？", isPresented: $showLockAlert) {
            Button("取消", role: .cancel) {}
            Button(viewModel.isLocked ? "解除锁定" : "立即锁定", role: viewModel.isLocked ? nil : .destructive) {
                Task { await viewModel.toggleGroupLock(locked: !viewModel.isLocked) }
            }
        } message: {
            Text(viewModel.isLocked
                 ? "解锁后，所有群成员将恢复查看历史消息与继续聊天的权限。"
                 : "锁定后将立即阻断所有人查看历史消息、发送消息及接收推送，避免群内私密内容泄露。此操作不是删除群组，仅群主本人可以解除锁定。")
        }
    }

    private var lockedOverlay: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(Color.orange.opacity(0.16))
                    .frame(width: 88, height: 88)
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.orange)
            }

            Text("群组已紧急锁定")
                .font(.title2.weight(.bold))

            Text("为防止敏感内容泄露，本群已被管理员或群主临时锁定。历史消息、发送消息与推送通知均已暂停，且仅群主本人可以解除锁定。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)

            if viewModel.canUnlockGroup {
                Button {
                    showLockAlert = true
                } label: {
                    Label("由群主解除锁定", systemImage: "lock.open.fill")
                        .font(.headline)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .clipShape(Capsule())
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func proactiveInsightBanner(_ insight: ChatAIInsight) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appState.accent.color)
                Text(insight.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appState.accent.color)
                    .lineLimit(1)
                Spacer()
                Button {
                    Task { await viewModel.dismissInsight(insight.id) }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            Text(insight.body)
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(2)
            if !insight.suggestedPrompts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(insight.suggestedPrompts, id: \.self) { prompt in
                            Button {
                                viewModel.draftText = prompt
                                isComposerFocused = true
                                Haptics.light()
                            } label: {
                                Text("💬 \(prompt)")
                                    .font(.caption2.weight(.medium))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(appState.accent.color.opacity(0.14), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(appState.accent.color.opacity(0.25), lineWidth: 0.75)
        )
        .padding(.horizontal, 10)
        .padding(.top, 6)
    }

    private func pinnedBanner(_ pin: ChatPin) -> some View {
        Button {
            Haptics.selection()
            if let targetId = viewModel.cyclePinAndReturnTargetId() {
                pendingJumpMessageId = targetId
            }
        } label: {
            HStack(spacing: 10) {
                VStack(spacing: 2) {
                    let count = min(4, max(1, viewModel.pins.count))
                    ForEach(0..<count, id: \.self) { idx in
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(idx == (viewModel.activePinIndex % count) ? appState.accent.color : appState.accent.color.opacity(0.28))
                            .frame(width: 2.5, height: count == 1 ? 28 : max(6, 26 / CGFloat(count)))
                    }
                }

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(viewModel.pins.count > 1 ? "置顶消息 #\(viewModel.activePinIndex + 1)/\(viewModel.pins.count)" : "置顶消息")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(appState.accent.color)
                    }
                    Text(pin.message.content.isEmpty ? (pin.message.attachment?.fileName ?? "[媒体消息]") : pin.message.content)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "pin.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider().opacity(0.5) }
        }
        .buttonStyle(.plain)
    }

    private var searchBarOverlay: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索本对话消息…", text: $viewModel.searchQuery)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit {
                        Task {
                            await viewModel.runSearch()
                            if let first = viewModel.searchResults.first {
                                pendingJumpMessageId = viewModel.ensureMessageLoadedForJump(first)
                            }
                        }
                    }

                if viewModel.isSearching {
                    ProgressView().scaleEffect(0.8)
                } else if !viewModel.searchResults.isEmpty {
                    Text("\(viewModel.activeSearchIndex + 1)/\(viewModel.searchResults.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Button {
                        Haptics.selection()
                        if let id = viewModel.stepSearch(delta: -1) { pendingJumpMessageId = id }
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.caption.weight(.semibold))
                            .frame(width: 26, height: 26)
                    }

                    Button {
                        Haptics.selection()
                        if let id = viewModel.stepSearch(delta: 1) { pendingJumpMessageId = id }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .frame(width: 26, height: 26)
                    }
                }

                Button("关闭") {
                    Haptics.selection()
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.9)) {
                        viewModel.isSearchPresented = false
                    }
                    viewModel.searchQuery = ""
                    viewModel.searchResults = []
                }
                .font(.subheadline)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.bar)

            if !viewModel.searchResults.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(viewModel.searchResults.prefix(15).enumerated()), id: \.element.id) { idx, res in
                            let selected = idx == viewModel.activeSearchIndex
                            Button {
                                Haptics.selection()
                                viewModel.activeSearchIndex = idx
                                pendingJumpMessageId = viewModel.ensureMessageLoadedForJump(res)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(res.sender)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(selected ? .white : appState.accent.color)
                                    Text(res.content)
                                        .font(.caption)
                                        .foregroundStyle(selected ? .white : .primary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    selected ? appState.accent.color : Color(UIColor.secondarySystemBackground),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                            }
                            .buttonStyle(TactilePressButtonStyle(scale: 0.96))
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
                }
                .background(.bar)
            }
            Divider().opacity(0.5)
        }
    }

    private func downloadAndShareFile(_ attachment: Attachment) async {
        guard let url = attachment.originalAbsoluteURL else { return }
        appState.showToast("正在下载 \(attachment.fileName)…", icon: "arrow.down.circle.fill")
        do {
            let localURL = try await MediaCache.shared.downloadFile(from: url, fileName: attachment.fileName)
            Haptics.success()
            downloadedShareFile = DownloadedFileWrapper(url: localURL)
        } catch {
            Haptics.error()
            appState.showToast("下载失败：\(error.localizedDescription)", icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }
}

/// Isolated navigation title so live typing, presence, or connecting indicator updates
/// never invalidate `ChatScreen`'s body or the message timeline.
private struct ChatNavigationTitleView: View {
    let viewModel: ChatViewModel
    let accentColor: Color
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 9) {
                AvatarView(
                    title: viewModel.title,
                    avatarEmoji: viewModel.avatarEmoji,
                    seed: viewModel.roomId,
                    size: 34,
                    isOnline: viewModel.isPeerOnline
                )
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(viewModel.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if viewModel.isLocked {
                            Image(systemName: "lock.shield.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }
                    HStack(spacing: 4) {
                        if viewModel.isConnecting {
                            ProgressView()
                                .controlSize(.mini)
                        }
                        Text(viewModel.subtitle)
                            .font(.caption2)
                            .foregroundStyle(
                                (!viewModel.typingUsers.isEmpty || viewModel.isPeerOnline)
                                    ? accentColor
                                    : Color.secondary
                            )
                            .lineLimit(1)
                    }
                }
            }
        }
        .buttonStyle(TactilePressButtonStyle(scale: 0.97))
    }
}

/// Dedicated 120Hz timeline view: reads only precomputed `timelineRows` and never observes
/// composer draft text, presence counts, or typing updates directly.
private struct ChatTimelineView: View {
    let viewModel: ChatViewModel
    let currentUserId: String
    let accentColor: Color
    let keyboard: KeyboardSyncObserver

    @Binding var paginationArmed: Bool
    @Binding var pendingJumpMessageId: String?

    let onReply: (ChatMessage) -> Void
    let onEdit: (ChatMessage) -> Void
    let onForward: (ChatMessage) -> Void
    let onViewReadReceipts: (ChatMessage) -> Void
    let onTapFailed: (ChatMessage) -> Void
    let onOpenPhoto: (PhotoViewerItem) -> Void
    let onDownloadFile: (Attachment) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    let rows = viewModel.timelineRows
                    let isGroup = !viewModel.isDirect
                    let topOverlayReserve: CGFloat = (viewModel.isSearchPresented ? 52 : 0) + (viewModel.currentPin != nil ? 46 : 0)

                    LazyVStack(spacing: 3) {
                        if viewModel.hasMoreHistory && paginationArmed && !rows.isEmpty {
                            HStack(spacing: 8) {
                                if viewModel.isLoadingOlder {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text("正在加载更早的消息…")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("继续上滑加载更早消息")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .id("load-older-\(rows.first?.id ?? "none")")
                            .onAppear {
                                Task { await loadOlderPreservingScroll(proxy: proxy) }
                            }
                        }

                        if viewModel.isLoadingInitial && rows.isEmpty {
                            VStack(spacing: 12) {
                                ProgressView()
                                Text("同步历史消息…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.top, 90)
                        } else if rows.isEmpty && viewModel.hasCompletedInitialLoad {
                            ContentUnavailableView(
                                "还没有消息",
                                systemImage: "bubble.left.and.bubble.right",
                                description: Text("发送第一条消息开始对话")
                            )
                            .padding(.top, 60)
                        } else {
                            ForEach(rows) { row in
                                if row.showDayPill {
                                    Text(row.dayLabel)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 4)
                                        .background(EchoColors.servicePill, in: Capsule())
                                        .padding(.vertical, 8)
                                }

                                let msg = row.message
                                MessageBubbleView(
                                    row: row,
                                    isGroup: isGroup,
                                    currentUserId: currentUserId,
                                    accentColor: accentColor,
                                    onReply: { onReply(msg) },
                                    onTapReplyTarget: { targetId in
                                        scrollToMessage(targetId, proxy: proxy)
                                    },
                                    onEdit: { onEdit(msg) },
                                    onRecall: { viewModel.recall(msg) },
                                    onForward: { onForward(msg) },
                                    onSaveFavorite: { Task { await viewModel.saveToFavorites(msg) } },
                                    onTogglePin: { Task { await viewModel.togglePin(msg) } },
                                    onViewReadReceipts: { onViewReadReceipts(msg) },
                                    onReact: { emoji in viewModel.toggleReaction(emoji, on: msg) },
                                    onTapFailed: { onTapFailed(msg) },
                                    onPlayVoice: { viewModel.markVoiceListened(msg) },
                                    onOpenPhoto: onOpenPhoto,
                                    onDownloadFile: onDownloadFile
                                )
                                .equatable()
                                .id(row.id)
                                .padding(.top, row.samePrevSender ? 1 : 6)
                                .onAppear {
                                    if row.index <= 4 && paginationArmed && viewModel.hasMoreHistory && !viewModel.isLoadingOlder {
                                        Task { await loadOlderPreservingScroll(proxy: proxy) }
                                    }
                                }
                            }
                        }

                        ChatLiveTypingRow(viewModel: viewModel, accentColor: accentColor)

                        Color.clear
                            .frame(height: 6)
                            .id("bottom-anchor")
                            .onAppear {
                                if viewModel.isScrolledUp {
                                    viewModel.isScrolledUp = false
                                }
                                if viewModel.unreadWhileScrolledUp != 0 {
                                    viewModel.unreadWhileScrolledUp = 0
                                }
                                viewModel.markLatestReadIfAtBottom()
                            }
                            .onDisappear {
                                if paginationArmed && !keyboard.isTransitioning && !viewModel.isScrolledUp {
                                    viewModel.isScrolledUp = true
                                }
                            }
                    }
                    .padding(.top, 6 + topOverlayReserve)
                }
                .scrollDismissesKeyboard(.interactively)
                .defaultScrollAnchor(.bottom)
                .refreshable {
                    await loadOlderPreservingScroll(proxy: proxy)
                }
                .onAppear {
                    if !viewModel.timelineRows.isEmpty {
                        snapToBottomWithoutAnimation(proxy: proxy)
                    }
                }
                .onChange(of: viewModel.hasCompletedInitialLoad) { _, completed in
                    if completed {
                        if !viewModel.isScrolledUp && !viewModel.timelineRows.isEmpty {
                            snapToBottomWithoutAnimation(proxy: proxy)
                        }
                        Task {
                            try? await Task.sleep(for: .milliseconds(320))
                            paginationArmed = true
                        }
                    }
                }
                .onChange(of: viewModel.timelineRows.last?.id) { _, lastId in
                    guard lastId != nil, paginationArmed else { return }
                    if !viewModel.isScrolledUp || viewModel.timelineRows.last?.isOutgoing == true {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.9)) {
                            proxy.scrollTo("bottom-anchor", anchor: .bottom)
                        }
                    }
                }
                .onChange(of: pendingJumpMessageId) { _, targetId in
                    guard let targetId else { return }
                    pendingJumpMessageId = nil
                    scrollToMessage(targetId, proxy: proxy)
                }
                .onChange(of: keyboard.currentHeight) { _, newHeight in
                    if newHeight > 0 && !viewModel.isScrolledUp {
                        withAnimation(.easeOut(duration: keyboard.animationDuration)) {
                            proxy.scrollTo("bottom-anchor", anchor: .bottom)
                        }
                    }
                }

                ChatScrollToBottomOverlay(
                    viewModel: viewModel,
                    accentColor: accentColor,
                    onScrollToBottom: {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
                            proxy.scrollTo("bottom-anchor", anchor: .bottom)
                        }
                    }
                )
            }
        }
    }

    private func snapToBottomWithoutAnimation(proxy: ScrollViewProxy) {
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            proxy.scrollTo("bottom-anchor", anchor: .bottom)
        }
    }

    private func loadOlderPreservingScroll(proxy: ScrollViewProxy) async {
        guard let anchorId = await viewModel.loadOlderHistory() else { return }
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            proxy.scrollTo(anchorId, anchor: .top)
        }
    }

    private func scrollToMessage(_ messageId: String, proxy: ScrollViewProxy) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.88)) {
            proxy.scrollTo(messageId, anchor: .center)
            viewModel.highlightedMessageId = messageId
        }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if viewModel.highlightedMessageId == messageId {
                withAnimation(.easeOut(duration: 0.25)) { viewModel.highlightedMessageId = nil }
            }
        }
    }
}

/// Isolated observer for peer live typing preview so 180ms draft bursts never re-diff the message list.
private struct ChatLiveTypingRow: View {
    let viewModel: ChatViewModel
    let accentColor: Color

    var body: some View {
        let entries = viewModel.liveTypingList
        if !entries.isEmpty {
            HStack {
                LiveTypingPreviewBubble(
                    entries: entries,
                    isDirect: viewModel.isDirect,
                    accentColor: accentColor
                )
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .bottomLeading)))
        }
    }
}

/// Isolated observer for the scroll-to-bottom FAB so crossing the bottom anchor never invalidates the LazyVStack.
private struct ChatScrollToBottomOverlay: View {
    let viewModel: ChatViewModel
    let accentColor: Color
    let onScrollToBottom: () -> Void

    var body: some View {
        if viewModel.isScrolledUp {
            Button {
                Haptics.light()
                viewModel.unreadWhileScrolledUp = 0
                onScrollToBottom()
            } label: {
                ZStack(alignment: .top) {
                    Image(systemName: "chevron.down")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                        .frame(width: 42, height: 42)
                        .background(.regularMaterial, in: Circle())
                        .overlay(Circle().stroke(Color(UIColor.separator).opacity(0.35), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)

                    if viewModel.unreadWhileScrolledUp > 0 {
                        Text("\(viewModel.unreadWhileScrolledUp)")
                            .font(.caption2.weight(.bold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .frame(minWidth: 20, minHeight: 20)
                            .background(accentColor, in: Capsule())
                            .offset(y: -11)
                    }
                }
            }
            .buttonStyle(TactilePressButtonStyle(scale: 0.92))
            .padding(.trailing, 14)
            .padding(.bottom, 14)
            .transition(.scale(scale: 0.85).combined(with: .opacity))
            .accessibilityLabel("回到底部")
        }
    }
}

private struct DownloadedFileWrapper: Identifiable {
    let id = UUID()
    let url: URL
}
