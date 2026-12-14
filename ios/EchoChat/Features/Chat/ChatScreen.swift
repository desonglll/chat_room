import SwiftUI

struct ChatScreen: View {
    let roomId: String

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var viewModel: ChatViewModel
    @State private var showChatInfo = false
    @State private var showLockAlert = false
    @State private var activePhoto: PhotoViewerItem?
    @State private var forwardingMessage: ChatMessage?
    @State private var downloadedShareFile: DownloadedFileWrapper?
    @State private var showJumpToBottom = false
    @FocusState private var isComposerFocused: Bool

    init(roomId: String) {
        self.roomId = roomId
        self._viewModel = State(initialValue: ChatViewModel(roomId: roomId))
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            EchoColors.chatCanvas.ignoresSafeArea()

            if viewModel.isLocked {
                lockedOverlay
            } else {
                chatTimeline
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Button {
                    Haptics.light()
                    showChatInfo = true
                } label: {
                    HStack(spacing: 9) {
                        AvatarView(
                            title: viewModel.title,
                            avatarEmoji: viewModel.avatarEmoji,
                            seed: viewModel.roomId,
                            size: 34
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
                            Text(viewModel.subtitle)
                                .font(.caption2)
                                .foregroundStyle(viewModel.typingUsers.isEmpty ? Color.secondary : appState.accent.color)
                                .lineLimit(1)
                        }
                    }
                }
                .buttonStyle(.plain)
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
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                if viewModel.isSearchPresented && !viewModel.isLocked {
                    searchBarOverlay
                }
                if let latestPin = viewModel.pins.first, !viewModel.isLocked {
                    pinnedBanner(latestPin)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !viewModel.isLocked {
                NativeChatComposer(
                    viewModel: viewModel,
                    accentColor: appState.accent.color,
                    isInputFocused: $isComposerFocused
                )
            }
        }
        .task {
            await viewModel.start()
        }
        .onDisappear {
            viewModel.stop()
        }
        .sheet(isPresented: $showChatInfo) {
            ChatInfoSheet(viewModel: viewModel) {
                dismiss()
            }
        }
        .sheet(item: $forwardingMessage) { msg in
            ForwardSheet(message: msg)
        }
        .sheet(item: $downloadedShareFile) { file in
            ActivityShareSheet(items: [file.url])
                .ignoresSafeArea()
        }
        .fullScreenCover(item: $activePhoto) { photo in
            PhotoViewer(item: photo)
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

    private var chatTimeline: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        if viewModel.hasMoreHistory && !viewModel.messages.isEmpty {
                            Button {
                                Task { await viewModel.loadOlderHistory() }
                            } label: {
                                if viewModel.isLoadingOlder {
                                    ProgressView()
                                        .padding(.vertical, 10)
                                } else {
                                    Text("加载更早的消息")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 6)
                                        .background(.ultraThinMaterial, in: Capsule())
                                        .padding(.vertical, 8)
                                }
                            }
                            .buttonStyle(.plain)
                        }

                        if viewModel.isLoadingInitial && viewModel.messages.isEmpty {
                            ProgressView("加载消息…")
                                .padding(.top, 80)
                        } else if viewModel.messages.isEmpty {
                            ContentUnavailableView(
                                "还没有消息",
                                systemImage: "bubble.left.and.bubble.right",
                                description: Text("发送第一条消息开始对话")
                            )
                            .padding(.top, 60)
                        } else {
                            ForEach(Array(viewModel.messages.enumerated()), id: \.element.id) { index, msg in
                                let prev = index > 0 ? viewModel.messages[index - 1] : nil
                                let next = index + 1 < viewModel.messages.count ? viewModel.messages[index + 1] : nil
                                let showDayPill = prev == nil || DateFormatting.dayKey(prev?.createdAt) != DateFormatting.dayKey(msg.createdAt)
                                let samePrevSender = !showDayPill && prev?.senderId == msg.senderId && prev?.sender == msg.sender
                                let sameNextSender = next != nil && DateFormatting.dayKey(next?.createdAt) == DateFormatting.dayKey(msg.createdAt) && next?.senderId == msg.senderId && next?.sender == msg.sender
                                let isMine = msg.senderId == appState.currentUser?.id

                                if showDayPill {
                                    Text(DateFormatting.daySectionLabel(msg.createdAt))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 4)
                                        .background(EchoColors.servicePill, in: Capsule())
                                        .padding(.vertical, 8)
                                }

                                MessageBubbleView(
                                    message: msg,
                                    isOutgoing: isMine,
                                    isGroup: !viewModel.isDirect,
                                    showSenderHeader: !samePrevSender,
                                    showTail: !sameNextSender,
                                    isReadByPeer: viewModel.isMessageReadByPeer(msg),
                                    isPinned: viewModel.pins.contains(where: { $0.message.id == msg.id }),
                                    isHighlighted: viewModel.highlightedMessageId == msg.id,
                                    currentUserId: appState.currentUser?.id ?? "",
                                    accentColor: appState.accent.color,
                                    onReply: {
                                        viewModel.beginReply(to: msg)
                                        isComposerFocused = true
                                    },
                                    onTapReplyTarget: { targetId in
                                        scrollToMessage(targetId, proxy: proxy)
                                    },
                                    onEdit: {
                                        viewModel.beginEdit(msg)
                                        isComposerFocused = true
                                    },
                                    onRecall: { viewModel.recall(msg) },
                                    onForward: { forwardingMessage = msg },
                                    onSaveFavorite: { Task { await viewModel.saveToFavorites(msg) } },
                                    onTogglePin: { Task { await viewModel.togglePin(msg) } },
                                    onReact: { emoji in viewModel.toggleReaction(emoji, on: msg) },
                                    onOpenPhoto: { photo in activePhoto = photo },
                                    onDownloadFile: { att in Task { await downloadAndShareFile(att) } }
                                )
                                .id(msg.id)
                                .padding(.top, samePrevSender ? 1 : 6)
                            }
                        }

                        Color.clear
                            .frame(height: 10)
                            .id("bottom-anchor")
                            .onAppear { showJumpToBottom = false }
                            .onDisappear { showJumpToBottom = true }
                    }
                    .padding(.top, 8)
                }
                .scrollDismissesKeyboard(.interactively)
                .defaultScrollAnchor(.bottom)
                .onChange(of: viewModel.messages.last?.id) { _, lastId in
                    guard lastId != nil else { return }
                    if !showJumpToBottom || viewModel.messages.last?.senderId == appState.currentUser?.id {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) {
                            proxy.scrollTo("bottom-anchor", anchor: .bottom)
                        }
                    }
                }
                .onChange(of: isComposerFocused) { _, focused in
                    if focused && !showJumpToBottom {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                            withAnimation(.easeOut(duration: 0.22)) {
                                proxy.scrollTo("bottom-anchor", anchor: .bottom)
                            }
                        }
                    }
                }

                if showJumpToBottom {
                    Button {
                        Haptics.light()
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
                            proxy.scrollTo("bottom-anchor", anchor: .bottom)
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)
                            .frame(width: 40, height: 40)
                            .background(.ultraThinMaterial, in: Circle())
                            .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
                    }
                    .padding(.trailing, 14)
                    .padding(.bottom, 14)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel("回到底部")
                }
            }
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

    private func pinnedBanner(_ pin: ChatPin) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(appState.accent.color)
                .frame(width: 3, height: 28)

            VStack(alignment: .leading, spacing: 1) {
                Text("置顶消息")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appState.accent.color)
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

    private var searchBarOverlay: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索本对话消息…", text: $viewModel.searchQuery)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit { Task { await viewModel.runSearch() } }
                if viewModel.isSearching {
                    ProgressView().scaleEffect(0.8)
                }
                Button("关闭") {
                    viewModel.isSearchPresented = false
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
                        ForEach(viewModel.searchResults.prefix(12)) { res in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(res.sender)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(appState.accent.color)
                                Text(res.content)
                                    .font(.caption)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color(UIColor.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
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

    private func scrollToMessage(_ messageId: String, proxy: ScrollViewProxy) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.88)) {
            proxy.scrollTo(messageId, anchor: .center)
            viewModel.highlightedMessageId = messageId
        }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if viewModel.highlightedMessageId == messageId {
                withAnimation { viewModel.highlightedMessageId = nil }
            }
        }
    }

    private func downloadAndShareFile(_ attachment: Attachment) async {
        guard let url = attachment.originalAbsoluteURL else { return }
        appState.showToast("正在下载 \(attachment.fileName)…")
        do {
            let localURL = try await MediaCache.shared.downloadFile(from: url, fileName: attachment.fileName)
            Haptics.success()
            downloadedShareFile = DownloadedFileWrapper(url: localURL)
        } catch {
            Haptics.error()
            appState.showToast("下载失败：\(error.localizedDescription)")
        }
    }
}

private struct DownloadedFileWrapper: Identifiable {
    let id = UUID()
    let url: URL
}
