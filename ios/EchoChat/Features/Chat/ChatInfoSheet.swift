import SwiftUI

struct ChatInfoSheet: View {
    let viewModel: ChatViewModel
    let onPopChat: () -> Void

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    enum SharedTab: Int, CaseIterable {
        case media, files, pins

        var title: String {
            switch self {
            case .media: "图片"
            case .files: "文件"
            case .pins: "置顶"
            }
        }
    }

    @State private var sharedTab: SharedTab = .media
    @State private var memberships: [ChatMembership] = []
    @State private var sharedMedia: [ChatFileItem] = []
    @State private var sharedFiles: [ChatFileItem] = []
    @State private var inviteUsername = ""
    @State private var isInviting = false
    @State private var showLockConfirm = false
    @State private var showLeaveConfirm = false
    @State private var activeGallery: PhotoGallerySelection?
    @State private var shareFile: InfoDownloadedFile?
    @State private var editTitle = ""
    @State private var editDescription = ""
    @State private var showEditGroup = false

    private var isMuted: Bool {
        viewModel.conversation?.preferences.isMuted ?? false
    }

    private var mediaPhotoItems: [PhotoViewerItem] {
        sharedMedia.compactMap { item in
            guard item.attachment.isImage, let orig = item.attachment.originalAbsoluteURL else { return nil }
            return PhotoViewerItem(
                id: item.attachment.id,
                title: item.sender,
                subtitle: DateFormatting.chatListTime(item.createdAt),
                previewURL: item.attachment.previewAbsoluteURL,
                originalURL: orig,
                fileName: item.attachment.fileName
            )
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 12) {
                        AvatarView(
                            title: viewModel.title,
                            avatarEmoji: viewModel.avatarEmoji,
                            seed: viewModel.roomId,
                            size: 80
                        )
                        Text(viewModel.title)
                            .font(.title2.weight(.bold))
                        if viewModel.isDirect, let peer = viewModel.conversation?.peer {
                            Button {
                                UIPasteboard.general.string = "@\(peer.username)"
                                Haptics.light()
                                appState.showToast("已复制 @\(peer.username)", icon: "doc.on.doc.fill")
                            } label: {
                                Text("@\(peer.username)")
                                    .font(.subheadline)
                                    .foregroundStyle(appState.accent.color)
                            }
                            .buttonStyle(.plain)
                        }
                        if let desc = viewModel.chat?.description, !desc.isEmpty {
                            Text(desc)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        if viewModel.isLocked {
                            Label("群组已紧急锁定（仅群主可解锁）", systemImage: "lock.shield.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(.orange.opacity(0.14), in: Capsule())
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .listRowBackground(Color.clear)
                }

                Section("快捷操作") {
                    Toggle(isOn: Binding(
                        get: { isMuted },
                        set: { _ in Task { await toggleMute() } }
                    )) {
                        Label("消息免打扰", systemImage: isMuted ? "bell.slash.fill" : "bell.fill")
                    }

                    if !viewModel.isDirect && (viewModel.canLockGroup || viewModel.canUnlockGroup) {
                        Button(role: viewModel.isLocked ? nil : .destructive) {
                            showLockConfirm = true
                        } label: {
                            Label(
                                viewModel.isLocked ? "解除群组锁定（仅群主）" : "一键锁定群组（防泄露）",
                                systemImage: viewModel.isLocked ? "lock.open.fill" : "lock.shield.fill"
                            )
                        }
                    }

                    if !viewModel.isDirect && (viewModel.canLockGroup || viewModel.canUnlockGroup) {
                        Button {
                            editTitle = viewModel.title
                            editDescription = viewModel.chat?.description ?? ""
                            showEditGroup = true
                        } label: {
                            Label("编辑群名称与简介", systemImage: "pencil")
                        }
                    }
                }

                Section("共享内容") {
                    Picker("类型", selection: $sharedTab) {
                        ForEach(SharedTab.allCases, id: \.self) { t in
                            Text(t.title).tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowSeparator(.hidden)

                    switch sharedTab {
                    case .media:
                        if mediaPhotoItems.isEmpty {
                            Text("暂无共享图片")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), spacing: 6)], spacing: 6) {
                                ForEach(Array(mediaPhotoItems.prefix(18).enumerated()), id: \.element.id) { idx, photo in
                                    Button {
                                        Haptics.light()
                                        activeGallery = PhotoGallerySelection(items: mediaPhotoItems, initialIndex: idx)
                                    } label: {
                                        CachedAsyncImage(url: photo.previewURL, fallbackURL: photo.originalURL) { image in
                                            image.resizable().scaledToFill()
                                        } placeholder: {
                                            Color(UIColor.secondarySystemFill)
                                        }
                                        .frame(height: 86)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    }
                                    .buttonStyle(TactilePressButtonStyle(scale: 0.96))
                                }
                            }
                            .padding(.vertical, 4)
                        }

                    case .files:
                        if sharedFiles.isEmpty {
                            Text("暂无共享文件")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(sharedFiles.prefix(15)) { item in
                                Button {
                                    Task { await downloadFile(item.attachment) }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "doc.fill")
                                            .foregroundStyle(appState.accent.color)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.attachment.fileName)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Text("\(DateFormatting.formatBytes(item.attachment.sizeBytes)) · \(item.sender)")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "arrow.down.circle")
                                            .foregroundStyle(appState.accent.color)
                                    }
                                }
                            }
                        }

                    case .pins:
                        if viewModel.pins.isEmpty {
                            Text("暂无置顶消息")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(viewModel.pins) { pin in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(pin.message.sender)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(appState.accent.color)
                                        Spacer()
                                        Text(DateFormatting.chatListTime(pin.pinnedAt))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(pin.message.content.isEmpty ? (pin.message.attachment?.fileName ?? "[媒体]") : pin.message.content)
                                        .font(.subheadline)
                                        .lineLimit(2)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }

                if !viewModel.isDirect {
                    Section("邀请成员") {
                        HStack {
                            TextField("输入 @用户名 直接拉入群组", text: $inviteUsername)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Button("邀请") {
                                Task { await invite() }
                            }
                            .fontWeight(.semibold)
                            .disabled(inviteUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isInviting)
                        }
                    }

                    Section("群成员（\(memberships.count)）") {
                        ForEach(memberships) { member in
                            let isMe = member.userId == appState.currentUser?.id
                            Button {
                                if !isMe {
                                    Task { await openDirectChat(with: member) }
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    AvatarView(
                                        title: member.effectiveName,
                                        avatarEmoji: member.avatarEmoji,
                                        seed: member.userId,
                                        size: 38
                                    )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(member.effectiveName)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(.primary)
                                        Text("@\(member.username)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if member.role == "owner" || member.role == "admin" {
                                        Text(member.role == "owner" ? "群主" : "管理员")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(member.role == "owner" ? .orange : appState.accent.color)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background((member.role == "owner" ? Color.orange : appState.accent.color).opacity(0.14), in: Capsule())
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Section {
                        Button(role: .destructive) {
                            showLeaveConfirm = true
                        } label: {
                            Label(viewModel.canUnlockGroup ? "退出或解散群组" : "退出群组", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(viewModel.isDirect ? "联系人资料" : "群组详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                async let m = try? appState.api.listChatMembers(token: appState.token, chatId: viewModel.roomId)
                async let media = try? appState.api.listChatFiles(token: appState.token, chatId: viewModel.roomId, kind: "media")
                async let files = try? appState.api.listChatFiles(token: appState.token, chatId: viewModel.roomId, kind: "files")
                let (loadedMembers, loadedMedia, loadedFiles) = await (m, media, files)
                if let loadedMembers { memberships = loadedMembers.filter { $0.status == "active" } }
                if let loadedMedia { sharedMedia = loadedMedia.items }
                if let loadedFiles { sharedFiles = loadedFiles.items }
            }
            .alert(viewModel.isLocked ? "确认解锁群组？" : "一键锁定群组？", isPresented: $showLockConfirm) {
                Button("取消", role: .cancel) {}
                Button(viewModel.isLocked ? "解除锁定" : "立即锁定", role: viewModel.isLocked ? nil : .destructive) {
                    Task { await viewModel.toggleGroupLock(locked: !viewModel.isLocked) }
                }
            } message: {
                Text(viewModel.isLocked
                     ? "解锁后，所有群成员将恢复查看消息与继续聊天的权限。"
                     : "锁定后，普通成员与管理员将立即无法查看历史消息、发送消息或收到推送。此操作不是删除群组，且仅群主本人可以解除锁定。")
            }
            .alert("退出群组", isPresented: $showLeaveConfirm) {
                Button("取消", role: .cancel) {}
                Button("确认退出", role: .destructive) {
                    Task { await leaveGroup() }
                }
            } message: {
                Text("确定要退出「\(viewModel.title)」吗？")
            }
            .sheet(isPresented: $showEditGroup) {
                NavigationStack {
                    Form {
                        TextField("群名称", text: $editTitle)
                        TextField("群简介", text: $editDescription, axis: .vertical)
                            .lineLimit(3...6)
                    }
                    .navigationTitle("编辑群组")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消") { showEditGroup = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("保存") {
                                Task { await saveGroupEdits() }
                            }
                            .disabled(editTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
            .fullScreenCover(item: $activeGallery) { selection in
                PhotoViewer(items: selection.items, initialIndex: selection.initialIndex)
            }
            .sheet(item: $shareFile) { wrapper in
                ActivityShareSheet(items: [wrapper.url]).ignoresSafeArea()
            }
        }
    }

    private func toggleMute() async {
        Haptics.light()
        do {
            let next = isMuted ? "all" : "none"
            let prefs = try await appState.api.updateConversationPreferences(
                token: appState.token,
                chatId: viewModel.roomId,
                notificationLevel: next
            )
            if let idx = appState.conversations.firstIndex(where: { $0.roomId == viewModel.roomId }) {
                appState.conversations[idx].preferences = prefs
                appState.syncAppBadge()
            }
        } catch {
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func invite() async {
        let cleaned = inviteUsername.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "@", with: "")
        guard !cleaned.isEmpty else { return }
        isInviting = true
        defer { isInviting = false }
        do {
            let added = try await appState.api.inviteMember(token: appState.token, chatId: viewModel.roomId, username: cleaned)
            inviteUsername = ""
            if !memberships.contains(where: { $0.userId == added.userId }) {
                memberships.append(added)
            }
            Haptics.success()
            appState.showToast("已邀请 @\(added.username)", icon: "person.badge.plus")
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func openDirectChat(with member: ChatMembership) async {
        Haptics.light()
        do {
            let targetRoomId = try await appState.api.openDirectChat(token: appState.token, userId: member.userId)
            await appState.refreshConversations()
            dismiss()
            appState.openChat(roomId: targetRoomId)
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func downloadFile(_ att: Attachment) async {
        guard let url = att.originalAbsoluteURL else { return }
        appState.showToast("正在下载 \(att.fileName)…", icon: "arrow.down.circle.fill")
        do {
            let local = try await MediaCache.shared.downloadFile(from: url, fileName: att.fileName)
            shareFile = InfoDownloadedFile(url: local)
        } catch {
            appState.showToast("下载失败：\(error.localizedDescription)", icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func saveGroupEdits() async {
        do {
            let updated = try await appState.api.updateChat(
                token: appState.token,
                chatId: viewModel.roomId,
                title: editTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                description: editDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            appState.chatsById[updated.id] = updated
            await appState.refreshConversations()
            showEditGroup = false
            Haptics.success()
            appState.showToast("群信息已更新")
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func leaveGroup() async {
        do {
            try await appState.api.leaveChat(token: appState.token, chatId: viewModel.roomId)
            await appState.refreshConversations()
            dismiss()
            onPopChat()
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }
}

private struct InfoDownloadedFile: Identifiable {
    let id = UUID()
    let url: URL
}
