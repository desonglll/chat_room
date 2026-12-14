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
    @State private var allMemberships: [ChatMembership] = []
    @State private var inviteLinks: [InviteLink] = []
    @State private var sharedMedia: [ChatFileItem] = []
    @State private var sharedFiles: [ChatFileItem] = []
    @State private var inviteUsername = ""
    @State private var isInviting = false
    @State private var isCreatingLink = false

    @State private var showLockConfirm = false
    @State private var showLeaveConfirm = false
    @State private var showDeleteGroupConfirm = false
    @State private var showNicknameAlert = false
    @State private var myNicknameInput = ""
    @State private var showRemarkAlert = false
    @State private var peerRemarkInput = ""

    @State private var activeGallery: PhotoGallerySelection?
    @State private var shareFile: InfoDownloadedFile?
    @State private var editTitle = ""
    @State private var editDescription = ""
    @State private var showEditGroup = false

    private var isMuted: Bool {
        viewModel.conversation?.preferences.isMuted ?? false
    }

    private var activeMembers: [ChatMembership] {
        allMemberships.filter { $0.status == "active" }
    }

    private var pendingMembers: [ChatMembership] {
        allMemberships.filter { $0.status == "pending" }
    }

    private var myMembership: ChatMembership? {
        allMemberships.first(where: { $0.userId == appState.currentUser?.id })
    }

    private var isOwner: Bool {
        myMembership?.role == "owner" || viewModel.canUnlockGroup
    }

    private var isAdminOrOwner: Bool {
        myMembership?.role == "owner" || myMembership?.role == "admin" || viewModel.canLockGroup || viewModel.canUnlockGroup
    }

    private var primaryInviteLink: InviteLink? {
        inviteLinks.first(where: { $0.state == "active" && $0.isPrimary })
            ?? inviteLinks.first(where: { $0.state == "active" })
    }

    private var peerFriend: SocialUser? {
        guard let peerId = viewModel.conversation?.peer?.id else { return nil }
        return appState.friends.first(where: { $0.id == peerId })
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
                headerSection
                quickActionsSection
                if viewModel.isDirect {
                    directContactActionsSection
                } else {
                    groupInviteLinkSection
                    if isAdminOrOwner && !pendingMembers.isEmpty {
                        pendingJoinRequestsSection
                    }
                }
                sharedContentSection
                if !viewModel.isDirect {
                    inviteAndMembersSections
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
                await loadDetails()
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
                Button("确认退出", role: .destructive) { Task { await leaveGroup() } }
            } message: {
                Text("确定要退出「\(viewModel.title)」吗？")
            }
            .alert("解散群组", isPresented: $showDeleteGroupConfirm) {
                Button("取消", role: .cancel) {}
                Button("永久解散", role: .destructive) { Task { await disbandGroup() } }
            } message: {
                Text("解散后，群组及所有聊天记录将永久删除，无法恢复。如只需临时防泄露，请使用「一键锁定群组」。")
            }
            .alert("修改我在本群的昵称", isPresented: $showNicknameAlert) {
                TextField("群昵称（留空恢复默认）", text: $myNicknameInput)
                Button("取消", role: .cancel) {}
                Button("保存") { Task { await saveMyNickname() } }
            }
            .alert("设置好友备注", isPresented: $showRemarkAlert) {
                TextField("备注名（留空恢复原名）", text: $peerRemarkInput)
                Button("取消", role: .cancel) {}
                Button("保存") { Task { await savePeerRemark() } }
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
                            Button("保存") { Task { await saveGroupEdits() } }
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

    private var headerSection: some View {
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
    }

    private var quickActionsSection: some View {
        Section("快捷操作") {
            Toggle(isOn: Binding(
                get: { isMuted },
                set: { _ in Task { await toggleMute() } }
            )) {
                Label("消息免打扰", systemImage: isMuted ? "bell.slash.fill" : "bell.fill")
            }

            if !viewModel.isDirect && isAdminOrOwner {
                Button(role: viewModel.isLocked ? nil : .destructive) {
                    showLockConfirm = true
                } label: {
                    Label(
                        viewModel.isLocked ? "解除群组锁定（仅群主）" : "一键锁定群组（防泄露）",
                        systemImage: viewModel.isLocked ? "lock.open.fill" : "lock.shield.fill"
                    )
                }

                Button {
                    editTitle = viewModel.title
                    editDescription = viewModel.chat?.description ?? ""
                    showEditGroup = true
                } label: {
                    Label("编辑群名称与简介", systemImage: "pencil")
                }
            }

            if !viewModel.isDirect {
                Button {
                    myNicknameInput = myMembership?.nickname ?? ""
                    showNicknameAlert = true
                } label: {
                    HStack {
                        Label("我在本群的昵称", systemImage: "person.text.rectangle")
                        Spacer()
                        Text(myMembership?.nickname.isEmpty == false ? myMembership!.nickname : "未设置")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(.primary)
            }
        }
    }

    @ViewBuilder
    private var directContactActionsSection: some View {
        if let peer = viewModel.conversation?.peer {
            Section("联系人管理") {
                if let friend = peerFriend {
                    Button {
                        peerRemarkInput = friend.remark
                        showRemarkAlert = true
                    } label: {
                        HStack {
                            Label("设置备注名", systemImage: "pencil")
                            Spacer()
                            Text(friend.remark.isEmpty ? "未设置" : friend.remark)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                } else {
                    Button {
                        Task { await addPeerAsFriend(peer.id, username: peer.username) }
                    } label: {
                        Label("加为好友", systemImage: "person.badge.plus")
                    }
                }

                Button(role: .destructive) {
                    Task { await blockPeer(peer.id, username: peer.username) }
                } label: {
                    Label("拉黑该用户", systemImage: "hand.raised")
                }
            }
        }
    }

    private var groupInviteLinkSection: some View {
        Section("群邀请链接") {
            if let link = primaryInviteLink, let url = URL(string: link.shareURLString) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(link.shareURLString)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    HStack(spacing: 12) {
                        Button {
                            UIPasteboard.general.string = link.shareURLString
                            Haptics.light()
                            appState.showToast("已复制群邀请链接", icon: "link")
                        } label: {
                            Label("复制链接", systemImage: "doc.on.doc")
                                .font(.subheadline.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        ShareLink(item: url, subject: Text("邀请你加入「\(viewModel.title)」")) {
                            Label("分享链接", systemImage: "square.and.arrow.up")
                                .font(.subheadline.weight(.medium))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 3)
            } else if isAdminOrOwner {
                Button {
                    Task { await createInviteLink() }
                } label: {
                    HStack {
                        Label("生成群邀请链接", systemImage: "link.badge.plus")
                        Spacer()
                        if isCreatingLink { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(isCreatingLink)
            } else {
                Text("暂无公开邀请链接（可由群主/管理员创建）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var pendingJoinRequestsSection: some View {
        Section("待审核入群申请（\(pendingMembers.count)）") {
            ForEach(pendingMembers) { req in
                HStack(spacing: 12) {
                    AvatarView(title: req.effectiveName, avatarEmoji: req.avatarEmoji, seed: req.userId, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(req.effectiveName).font(.body.weight(.medium))
                        Text("@\(req.username)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("拒绝") {
                        Task { await handleMemberAction(req, action: "reject") }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("同意") {
                        Task { await handleMemberAction(req, action: "approve") }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }
    }

    private var sharedContentSection: some View {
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
    }

    @ViewBuilder
    private var inviteAndMembersSections: some View {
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

        Section("群成员（\(activeMembers.count)）") {
            ForEach(activeMembers) { member in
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
                .contextMenu {
                    if !isMe {
                        Button {
                            Task { await openDirectChat(with: member) }
                        } label: {
                            Label("发起私聊", systemImage: "bubble.right")
                        }

                        if isOwner && member.role != "owner" {
                            Button {
                                Task {
                                    await handleMemberAction(
                                        member,
                                        action: "set_role",
                                        role: member.role == "admin" ? "member" : "admin"
                                    )
                                }
                            } label: {
                                Label(
                                    member.role == "admin" ? "取消管理员" : "设为管理员",
                                    systemImage: member.role == "admin" ? "person.badge.minus" : "person.badge.shield.checkmark"
                                )
                            }
                        }

                        if isAdminOrOwner && member.role != "owner" && (isOwner || member.role != "admin") {
                            Divider()
                            Button(role: .destructive) {
                                Task { await handleMemberAction(member, action: "remove") }
                            } label: {
                                Label("移出群组", systemImage: "person.fill.xmark")
                            }
                        }
                    }
                }
            }
        }

        Section {
            if !isOwner {
                Button(role: .destructive) {
                    showLeaveConfirm = true
                } label: {
                    Label("退出群组", systemImage: "rectangle.portrait.and.arrow.right")
                }
            } else {
                Button(role: .destructive) {
                    showDeleteGroupConfirm = true
                } label: {
                    Label("解散群组（永久删除）", systemImage: "trash")
                }
            }
        }
    }

    private func loadDetails() async {
        async let m = try? appState.api.listChatMembers(token: appState.token, chatId: viewModel.roomId)
        async let media = try? appState.api.listChatFiles(token: appState.token, chatId: viewModel.roomId, kind: "media")
        async let files = try? appState.api.listChatFiles(token: appState.token, chatId: viewModel.roomId, kind: "files")
        async let links = viewModel.isDirect ? nil : (try? appState.api.listInviteLinks(token: appState.token, chatId: viewModel.roomId))
        let (loadedMembers, loadedMedia, loadedFiles, loadedLinks) = await (m, media, files, links)
        if let loadedMembers { allMemberships = loadedMembers }
        if let loadedMedia { sharedMedia = loadedMedia.items }
        if let loadedFiles { sharedFiles = loadedFiles.items }
        if let loadedLinks { inviteLinks = loadedLinks.links }
    }

    private func createInviteLink() async {
        isCreatingLink = true
        defer { isCreatingLink = false }
        do {
            let link = try await appState.api.createInviteLink(token: appState.token, chatId: viewModel.roomId)
            inviteLinks.insert(link, at: 0)
            Haptics.success()
            appState.showToast("已生成群邀请链接", icon: "link")
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func handleMemberAction(_ member: ChatMembership, action: String, role: String? = nil) async {
        do {
            _ = try await appState.api.updateChatMember(
                token: appState.token,
                chatId: viewModel.roomId,
                userId: member.userId,
                action: action,
                role: role
            )
            Haptics.success()
            if let loaded = try? await appState.api.listChatMembers(token: appState.token, chatId: viewModel.roomId) {
                allMemberships = loaded
            }
            appState.showToast("成员权限已更新")
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func saveMyNickname() async {
        do {
            _ = try await appState.api.setChatNickname(
                token: appState.token,
                chatId: viewModel.roomId,
                nickname: myNicknameInput.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            Haptics.success()
            appState.showToast("群昵称已更新")
            if let loaded = try? await appState.api.listChatMembers(token: appState.token, chatId: viewModel.roomId) {
                allMemberships = loaded
            }
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func savePeerRemark() async {
        guard let peerId = viewModel.conversation?.peer?.id else { return }
        do {
            try await appState.api.setFriendRemark(
                token: appState.token,
                userId: peerId,
                remark: peerRemarkInput.trimmingCharacters(in: .whitespacesAndNewlines)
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

    private func addPeerAsFriend(_ userId: String, username: String) async {
        do {
            try await appState.api.sendFriendRequest(token: appState.token, userId: userId)
            Haptics.success()
            appState.showToast("已向 @\(username) 发送好友申请", icon: "person.badge.plus")
            await appState.refreshContacts()
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    private func blockPeer(_ userId: String, username: String) async {
        do {
            try await appState.api.blockUser(token: appState.token, userId: userId)
            Haptics.warning()
            appState.showToast("已拉黑 @\(username)", icon: "hand.raised.fill", tint: .orange)
            await appState.refreshContacts()
            dismiss()
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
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
            if !allMemberships.contains(where: { $0.userId == added.userId }) {
                allMemberships.append(added)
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

    private func disbandGroup() async {
        do {
            try await appState.api.deleteChat(token: appState.token, chatId: viewModel.roomId)
            Haptics.success()
            appState.showToast("群组已解散")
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
