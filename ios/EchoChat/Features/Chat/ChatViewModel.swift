import Foundation
import Observation
import SwiftUI
import UIKit

struct LiveTypingState: Identifiable, Equatable, Sendable {
    let userId: String
    let username: String
    let action: String
    let content: String
    var id: String { userId }
}

/// Precomputed immutable row model so 120Hz scrolling performs zero date parsing,
/// zero dictionary allocations, and lets `MessageBubbleView` skip unchanged diffs via `Equatable`.
struct ChatTimelineRow: Identifiable, Equatable, Sendable {
    let index: Int
    let message: ChatMessage
    let isOutgoing: Bool
    let showDayPill: Bool
    let dayLabel: String
    let showSenderHeader: Bool
    let showTail: Bool
    let samePrevSender: Bool
    let timeText: String
    let readSummary: MessageReadSummary?
    let isPinned: Bool
    let isHighlighted: Bool

    var id: String { message.id }
}

@Observable
final class ChatViewModel {
    let roomId: String
    private let appState: AppState
    private let socket = ChatSocket()
    private let uploader = AttachmentUploader()

    var messages: [ChatMessage] = [] {
        didSet { rebuildTimelineRows() }
    }
    var timelineRows: [ChatTimelineRow] = []
    var pins: [ChatPin] = []
    var pinnedMessageIds: Set<String> = [] {
        didSet { rebuildTimelineRows() }
    }
    var activePinIndex: Int = 0
    var members: [ChatMember] = []
    var participants: [ChatMember] = [] {
        didSet { rebuildTimelineRows() }
    }
    var readReceipts: [String: String] = [:] { // userId -> lastReadMessageId
        didSet { rebuildTimelineRows() }
    }
    var readTimestamps: [String: String] = [:] // userId -> ISO read_at
    var lockStatus: GroupLockStatus?

    var connectionState: SocketConnectionState = .idle {
        didSet { updateConnectingIndicatorDebounce() }
    }
    var showConnectingIndicator = false
    var isLoadingInitial = true
    var hasCompletedInitialLoad = false
    var isLoadingOlder = false
    var hasMoreHistory = true
    var typingUsers: [String: String] = [:] // userId -> username
    var liveTyping: [String: LiveTypingState] = [:] // userId -> real-time input state

    var liveTypingList: [LiveTypingState] {
        liveTyping.values.sorted { $0.username.localizedCaseInsensitiveCompare($1.username) == .orderedAscending }
    }

    var draftText: String = "" {
        didSet {
            if editingTarget == nil {
                scheduleDraftPersist(draftText)
            }
        }
    }
    var replyTarget: ChatMessage?
    var editingTarget: ChatMessage?

    var uploadProgress: Double?
    var uploadFileName: String?

    var isSearchPresented = false
    var searchQuery = ""
    var searchResults: [ChatMessage] = []
    var activeSearchIndex: Int = 0
    var isSearching = false
    var highlightedMessageId: String? {
        didSet { rebuildTimelineRows() }
    }

    var isScrolledUp = false
    var unreadWhileScrolledUp = 0
    var activeInsights: [ChatAIInsight] = []

    private var typingTimers: [String: Task<Void, Never>] = [:]
    private var lastTypingSentAt: Date = .distantPast
    private var lastTypingContent: String = ""
    private var typingTrailingTask: Task<Void, Never>?
    private var isStarted = false
    private var isReplayingHistory = false
    private var replayBuffer: [ChatMessage] = []
    private var draftSaveTask: Task<Void, Never>?
    private var connectingDebounceTask: Task<Void, Never>?
    private var hasLoadedPinsOnce = false

    init(roomId: String, appState: AppState = .shared) {
        self.roomId = roomId
        self.appState = appState
        self.draftText = appState.draftsByRoomId[roomId] ?? ""
        let cached = appState.loadCachedMessages(for: roomId)
        if !cached.isEmpty {
            self.messages = cached
            self.isLoadingInitial = false
        }
        if let cachedPins = appState.cachedPinsByRoomId[roomId] {
            self.pins = cachedPins
            self.pinnedMessageIds = Set(cachedPins.map(\.message.id))
            self.hasLoadedPinsOnce = true
        }
        rebuildTimelineRows()
        self.socket.onStateChange = { [weak self] state in
            self?.connectionState = state
        }
        self.socket.onFrame = { [weak self] frame in
            self?.handleFrame(frame)
        }
    }

    var conversation: ConversationSummary? {
        appState.conversations.first(where: { $0.roomId == roomId })
    }

    var chat: Chat? {
        appState.chatsById[roomId] ?? conversation?.group
    }

    var title: String {
        conversation?.displayTitle ?? chat?.title ?? "聊天"
    }

    var avatarEmoji: String {
        conversation?.avatarEmoji ?? chat?.avatarEmoji ?? ""
    }

    var isDirect: Bool {
        conversation?.isDirect ?? (chat?.chatType == "direct")
    }

    var isLocked: Bool {
        if let lockStatus { return lockStatus.locked }
        return conversation?.locked ?? (chat?.isLocked ?? false)
    }

    var canLockGroup: Bool {
        guard !isDirect else { return false }
        if let lockStatus { return lockStatus.canLock }
        let role = chat?.membershipRole ?? conversation?.group?.membershipRole
        return role == "owner" || role == "admin"
    }

    var canUnlockGroup: Bool {
        guard !isDirect else { return false }
        if let lockStatus { return lockStatus.canUnlock }
        let role = chat?.membershipRole ?? conversation?.group?.membershipRole
        return isLocked && role == "owner"
    }

    var isConnecting: Bool {
        showConnectingIndicator
    }

    var currentPin: ChatPin? {
        guard !pins.isEmpty else { return nil }
        let safeIdx = activePinIndex % pins.count
        return pins[safeIdx]
    }

    var typingSummary: String {
        guard !typingUsers.isEmpty else { return "" }
        let names = typingUsers.values.sorted().prefix(2).joined(separator: "、")
        return isDirect ? "正在输入…" : "\(names) 正在输入…"
    }

    var isPeerOnline: Bool {
        guard isDirect, let peerId = conversation?.peer?.id else { return false }
        if appState.userStatuses[peerId]?.isOnline == true { return true }
        return members.contains { $0.userId == peerId }
    }

    var onlineMembersCount: Int {
        var ids = Set(members.map(\.userId))
        for p in participants where appState.userStatuses[p.userId]?.isOnline == true {
            ids.insert(p.userId)
        }
        return ids.count
    }

    var subtitle: String {
        if !typingUsers.isEmpty {
            return typingSummary
        }
        if isLocked {
            return "群组已锁定"
        }
        switch connectionState {
        case .connecting where showConnectingIndicator:
            return "连接中…"
        case .reconnecting where showConnectingIndicator:
            return "正在重新连接…"
        case .failed:
            return "连接断开"
        default:
            break
        }
        if isDirect {
            if isPeerOnline { return "在线" }
            if let peerId = conversation?.peer?.id, let status = appState.userStatuses[peerId] {
                let text = status.localizedText
                if !text.isEmpty { return text }
            }
            return "离线"
        }
        let total = max(participants.count, chat?.memberCount ?? 0)
        let online = max(members.count, onlineMembersCount)
        if total > 0 {
            return online > 0 ? "\(total) 位成员 · \(online) 人在线" : "\(total) 位成员"
        }
        return "在线"
    }

    var photoGalleryItems: [PhotoViewerItem] {
        messages.compactMap { msg in
            guard !msg.isRecalled,
                  let att = msg.attachment,
                  att.isImage,
                  let original = att.originalAbsoluteURL else { return nil }
            return PhotoViewerItem(
                id: att.id,
                title: msg.sender,
                subtitle: DateFormatting.chatListTime(msg.createdAt),
                caption: msg.content,
                previewURL: att.previewAbsoluteURL,
                originalURL: original,
                fileName: att.fileName
            )
        }
    }

    func start() async {
        guard !isStarted else { return }
        isStarted = true
        appState.activeChatId = roomId
        appState.markConversationReadLocally(roomId)

        socket.connect(roomId: roomId, token: appState.token)

        async let historyTask: () = loadInitialHistory()
        async let pinsTask: () = refreshPins()
        async let lockTask: () = refreshLockStatus()
        _ = await (historyTask, pinsTask, lockTask)
    }

    func stop() {
        isStarted = false
        draftSaveTask?.cancel()
        connectingDebounceTask?.cancel()
        if editingTarget == nil {
            appState.setDraft(draftText, for: roomId)
        }
        cancelTypingPreview()
        socket.disconnect()
        for t in typingTimers.values { t.cancel() }
        typingTimers.removeAll()
        if appState.activeChatId == roomId {
            appState.activeChatId = nil
        }
        VoiceManager.shared.stopPlayback()
    }

    private func scheduleDraftPersist(_ text: String) {
        draftSaveTask?.cancel()
        draftSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, !Task.isCancelled else { return }
            self.appState.setDraft(text, for: self.roomId)
        }
    }

    private func updateConnectingIndicatorDebounce() {
        connectingDebounceTask?.cancel()
        if connectionState == .connecting || connectionState == .reconnecting {
            connectingDebounceTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(700))
                guard let self, !Task.isCancelled else { return }
                if self.connectionState == .connecting || self.connectionState == .reconnecting {
                    self.showConnectingIndicator = true
                }
            }
        } else {
            showConnectingIndicator = false
        }
    }

    func loadInitialHistory() async {
        isLoadingInitial = messages.isEmpty
        defer {
            isLoadingInitial = false
            hasCompletedInitialLoad = true
        }
        do {
            let loaded = try await appState.api.listMessages(token: appState.token, chatId: roomId, limit: 50)
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                mergeMessages(loaded)
                hasMoreHistory = loaded.count >= 50
            }
            persistRoomCache()
            sendReadReceiptForLatest()
        } catch {
            // Keep cached / WS-loaded messages if any.
        }
    }

    /// Loads older history strictly before the oldest persisted message.
    /// Returns the previous oldest message id if new older messages were prepended so the caller can preserve scroll anchor.
    @discardableResult
    func loadOlderHistory() async -> String? {
        guard hasCompletedInitialLoad,
              !isLoadingOlder,
              hasMoreHistory,
              let oldest = messages.first(where: { $0.deliveryState != .sending && $0.deliveryState != .failed }) else {
            return nil
        }
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        let anchorId = oldest.id
        let countBefore = messages.count
        do {
            let older = try await appState.api.listMessages(token: appState.token, chatId: roomId, before: oldest.id, limit: 50)
            if older.isEmpty {
                hasMoreHistory = false
                return nil
            }
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                mergeMessages(older)
            }
            let added = messages.count - countBefore
            hasMoreHistory = older.count >= 50 && added > 0
            persistRoomCache()
            return added > 0 ? anchorId : nil
        } catch {
            appState.showToast("加载历史消息失败", icon: "exclamationmark.triangle.fill", tint: .orange)
            return nil
        }
    }

    func refreshPins() async {
        if let loaded = try? await appState.api.listPins(token: appState.token, chatId: roomId) {
            var tx = Transaction()
            tx.disablesAnimations = !hasLoadedPinsOnce
            withTransaction(tx) {
                pins = loaded
                pinnedMessageIds = Set(loaded.map(\.message.id))
                hasLoadedPinsOnce = true
                if activePinIndex >= pins.count { activePinIndex = 0 }
            }
            appState.cachedPinsByRoomId[roomId] = loaded
        }
    }

    private func persistRoomCache() {
        let persisted = messages.filter { $0.deliveryState != .sending && $0.deliveryState != .failed }
        appState.saveCachedMessages(persisted, for: roomId)
    }

    func cyclePinAndReturnTargetId() -> String? {
        guard !pins.isEmpty else { return nil }
        let target = pins[activePinIndex % pins.count].message.id
        if pins.count > 1 {
            activePinIndex = (activePinIndex + 1) % pins.count
        }
        return target
    }

    func refreshLockStatus() async {
        guard !isDirect else { return }
        if let status = try? await appState.api.getGroupLock(token: appState.token, chatId: roomId) {
            lockStatus = status
        }
    }

    func toggleGroupLock(locked: Bool) async {
        do {
            let updated = try await appState.api.setGroupLock(token: appState.token, chatId: roomId, locked: locked)
            lockStatus = updated
            Haptics.success()
            appState.showToast(
                locked ? "已一键锁定群组（仅群主可解锁）" : "群组已解锁，恢复正常聊天",
                icon: locked ? "lock.shield.fill" : "lock.open.fill",
                tint: locked ? .orange : .green
            )
            await appState.refreshConversations()
            if !locked {
                socket.connect(roomId: roomId, token: appState.token)
                await loadInitialHistory()
            }
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    // MARK: - Sending & Actions

    func notifyTypingIfNeeded() {
        let preview = String(draftText.prefix(512))
        let trimmed = preview.trimmingCharacters(in: .whitespacesAndNewlines)
        typingTrailingTask?.cancel()
        typingTrailingTask = nil
        if trimmed.isEmpty {
            if !lastTypingContent.isEmpty {
                lastTypingContent = ""
                lastTypingSentAt = .distantPast
                socket.sendJSON(["type": "typing", "content": "", "action": "cancel"])
            }
            return
        }
        let now = Date()
        let elapsed = now.timeIntervalSince(lastTypingSentAt)
        let changed = preview != lastTypingContent
        if (changed && elapsed >= 0.18) || elapsed >= 3.5 {
            lastTypingSentAt = now
            lastTypingContent = preview
            socket.sendJSON(["type": "typing", "content": preview, "action": "typing"])
            return
        }
        guard changed else { return }
        let waitNs = UInt64(max(0.02, 0.18 - elapsed) * 1_000_000_000)
        typingTrailingTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: waitNs)
            guard !Task.isCancelled, let self else { return }
            let latest = String(self.draftText.prefix(512))
            if latest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
            self.lastTypingSentAt = Date()
            self.lastTypingContent = latest
            self.socket.sendJSON(["type": "typing", "content": latest, "action": "typing"])
        }
    }

    func cancelTypingPreview() {
        typingTrailingTask?.cancel()
        typingTrailingTask = nil
        if !lastTypingContent.isEmpty {
            lastTypingContent = ""
            lastTypingSentAt = .distantPast
            socket.sendJSON(["type": "typing", "content": "", "action": "cancel"])
        }
    }

    func fetchRoomPresence() async throws -> RoomPresenceSnapshot {
        try await appState.api.getRoomPresence(token: appState.token, chatId: roomId)
    }

    func sendTextOrSaveEdit() {
        let content = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        cancelTypingPreview()

        if let editing = editingTarget {
            draftText = ""
            editingTarget = nil
            Haptics.light()
            socket.sendJSON([
                "type": "edit",
                "message_id": editing.id,
                "content": content,
            ])
            if let idx = messages.firstIndex(where: { $0.id == editing.id }) {
                messages[idx].content = content
                messages[idx].editedAt = ISO8601DateFormatter().string(from: Date())
            }
            return
        }

        let clientId = UUID().uuidString.lowercased()
        let reply = replyTarget
        draftText = ""
        appState.setDraft("", for: roomId)
        replyTarget = nil
        Haptics.light()

        if let me = appState.currentUser {
            let replyPreview = reply.map { target in
                ReplyPreview(
                    messageId: target.id,
                    sender: target.sender,
                    content: target.content,
                    attachmentFileName: target.attachment?.fileName,
                    recalled: target.isRecalled,
                    quote: nil,
                    quoteModified: nil,
                    chatId: nil,
                    chatTitle: nil
                )
            }
            let optimistic = ChatMessage(
                id: clientId,
                roomId: roomId,
                clientMessageId: clientId,
                senderId: me.id,
                sender: me.effectiveName,
                senderAvatar: me.avatarEmoji,
                content: content,
                attachment: nil,
                replyTo: replyPreview,
                recalledAt: nil,
                editedAt: nil,
                createdAt: ISO8601DateFormatter().string(from: Date()),
                favoriteId: nil,
                forwardedFrom: nil,
                reactions: [],
                voice: nil,
                videoNote: nil,
                silent: nil,
                contact: nil,
                linkPreview: nil,
                location: nil,
                groupedId: nil,
                deliveryState: .sending
            )
            messages.append(optimistic)
            appState.applyLatestLocalMessage(optimistic, in: roomId)
        }

        var payload: [String: Any] = [
            "type": "message",
            "content": content,
            "client_message_id": clientId,
        ]
        if let reply {
            payload["reply_to"] = reply.id
        }
        let ok = socket.sendJSON(payload)
        if !ok, let idx = messages.firstIndex(where: { $0.clientMessageId == clientId }) {
            messages[idx].deliveryState = .failed
            appState.showToast("连接中，点击红色感叹号可重发", icon: "wifi.exclamationmark", tint: .orange)
        }
    }

    func retryFailedMessage(_ message: ChatMessage) {
        guard let idx = messages.firstIndex(where: { $0.id == message.id }) else { return }
        let clientId = UUID().uuidString.lowercased()
        messages[idx].deliveryState = .sending
        var payload: [String: Any] = [
            "type": "message",
            "content": message.content,
            "client_message_id": clientId,
        ]
        if let replyId = message.replyTo?.messageId {
            payload["reply_to"] = replyId
        }
        messages.remove(at: idx)
        if let me = appState.currentUser {
            let optimistic = ChatMessage(
                id: clientId,
                roomId: roomId,
                clientMessageId: clientId,
                senderId: me.id,
                sender: me.effectiveName,
                senderAvatar: me.avatarEmoji,
                content: message.content,
                attachment: nil,
                replyTo: message.replyTo,
                recalledAt: nil,
                editedAt: nil,
                createdAt: ISO8601DateFormatter().string(from: Date()),
                favoriteId: nil,
                forwardedFrom: nil,
                reactions: [],
                voice: nil,
                videoNote: nil,
                silent: nil,
                contact: nil,
                linkPreview: nil,
                location: nil,
                groupedId: nil,
                deliveryState: .sending
            )
            messages.append(optimistic)
        }
        if !socket.sendJSON(payload), let newIdx = messages.firstIndex(where: { $0.id == clientId }) {
            messages[newIdx].deliveryState = .failed
            Haptics.error()
            appState.showToast("重发失败，请检查网络连接", icon: "wifi.exclamationmark", tint: .red)
        } else {
            Haptics.light()
        }
    }

    func deleteFailedMessage(_ message: ChatMessage) {
        messages.removeAll { $0.id == message.id }
        Haptics.selection()
    }

    func beginReply(to message: ChatMessage) {
        editingTarget = nil
        replyTarget = message
        Haptics.medium()
    }

    func beginEdit(_ message: ChatMessage) {
        replyTarget = nil
        editingTarget = message
        draftText = message.content
        Haptics.selection()
    }

    func cancelComposeContext() {
        replyTarget = nil
        if editingTarget != nil {
            editingTarget = nil
            draftText = appState.draftsByRoomId[roomId] ?? ""
        }
    }

    func recall(_ message: ChatMessage) {
        Haptics.medium()
        socket.sendJSON([
            "type": "recall",
            "message_id": message.id,
        ])
    }

    func toggleReaction(_ emoji: String, on message: ChatMessage) {
        Haptics.light()
        let myId = appState.currentUser?.id ?? ""
        let alreadyActive = message.reactions.first(where: { $0.emoji == emoji })?.userIds.contains(myId) ?? false
        socket.sendJSON([
            "type": "reaction",
            "message_id": message.id,
            "emoji": emoji,
            "active": !alreadyActive,
        ])
    }

    func togglePin(_ message: ChatMessage) async {
        Haptics.light()
        let isPinned = pins.contains(where: { $0.message.id == message.id })
        do {
            if isPinned {
                try await appState.api.unpinMessage(token: appState.token, chatId: roomId, messageId: message.id)
                appState.showToast("已取消置顶", icon: "pin.slash.fill")
            } else {
                try await appState.api.pinMessage(token: appState.token, chatId: roomId, messageId: message.id)
                appState.showToast("已置顶消息", icon: "pin.fill")
            }
            await refreshPins()
        } catch {
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    func saveToFavorites(_ message: ChatMessage) async {
        do {
            try await appState.api.saveMessageToFavorites(token: appState.token, messageId: message.id)
            Haptics.success()
            appState.showToast("已保存到收藏夹", icon: "bookmark.fill")
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    func markVoiceListened(_ message: ChatMessage) {
        guard message.senderId != appState.currentUser?.id, message.voice?.listened == false else { return }
        if let idx = messages.firstIndex(where: { $0.id == message.id }) {
            messages[idx].voice?.listened = true
        }
        Task {
            await appState.api.markVoiceListened(token: appState.token, messageId: message.id)
        }
    }

    func uploadPhotos(_ images: [UIImage], caption: String = "", compress: Bool = true) async {
        guard !images.isEmpty else { return }
        let total = images.count
        for (idx, image) in images.enumerated() {
            let photoData: Data? = if compress {
                AttachmentUploader.compressPhoto(image, maxEdge: 1600, quality: 0.80)
            } else {
                image.jpegData(compressionQuality: 0.94)
            }
            guard let data = photoData else { continue }
            let name = total > 1
                ? "IMG_\(Int(Date().timeIntervalSince1970))_\(idx + 1).jpg"
                : "IMG_\(Int(Date().timeIntervalSince1970)).jpg"
            let label = total > 1 ? "图片 (\(idx + 1)/\(total))" : name
            let itemCaption = idx == 0 ? caption : ""
            await uploadData(data, fileName: name, displayName: label, mimeType: "image/jpeg", caption: itemCaption)
        }
    }

    func uploadPhoto(_ image: UIImage, caption: String = "") async {
        await uploadPhotos([image], caption: caption, compress: appState.compressPhotosByDefault)
    }

    func uploadFile(url: URL) async {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let fileName = url.lastPathComponent
            let ext = url.pathExtension.lowercased()
            let mimeType: String = switch ext {
            case "jpg", "jpeg": "image/jpeg"
            case "png": "image/png"
            case "gif": "image/gif"
            case "webp": "image/webp"
            case "mp4", "mov": "video/mp4"
            case "pdf": "application/pdf"
            case "zip": "application/zip"
            case "txt": "text/plain"
            case "apk": "application/vnd.android.package-archive"
            default: "application/octet-stream"
            }
            await uploadData(data, fileName: fileName, displayName: fileName, mimeType: mimeType, caption: "")
        } catch {
            Haptics.error()
            appState.showToast("读取文件失败：\(error.localizedDescription)", icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    func uploadData(_ data: Data, fileName: String, displayName: String? = nil, mimeType: String, caption: String) async {
        uploadFileName = displayName ?? fileName
        uploadProgress = 0.02
        let replyId = replyTarget?.id
        replyTarget = nil
        defer {
            uploadProgress = nil
            uploadFileName = nil
        }
        do {
            let msg = try await uploader.upload(
                token: appState.token,
                chatId: roomId,
                data: data,
                fileName: fileName,
                mimeType: mimeType,
                caption: caption,
                replyTo: replyId,
                onProgress: { [weak self] progress in
                    Task { @MainActor in
                        self?.uploadProgress = progress
                    }
                }
            )
            upsertMessage(msg)
            appState.applyLatestLocalMessage(msg, in: roomId)
            Haptics.success()
        } catch {
            Haptics.error()
            appState.showToast("上传失败：\(error.localizedDescription)", icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    func sendVoice(data: Data, durationMs: Int, waveform: [Int]) async {
        let replyId = replyTarget?.id
        replyTarget = nil
        do {
            let msg = try await appState.api.sendVoice(
                token: appState.token,
                chatId: roomId,
                audioData: data,
                fileName: "voice-\(Int(Date().timeIntervalSince1970)).m4a",
                durationMs: durationMs,
                waveform: waveform,
                replyTo: replyId
            )
            upsertMessage(msg)
            appState.applyLatestLocalMessage(msg, in: roomId)
            Haptics.success()
        } catch {
            Haptics.error()
            appState.showToast("发送语音失败：\(error.localizedDescription)", icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }

    func runSearch() async {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            searchResults = []
            activeSearchIndex = 0
            return
        }
        isSearching = true
        defer { isSearching = false }
        let found = (try? await appState.api.searchMessages(token: appState.token, chatId: roomId, query: q)) ?? []
        searchResults = found
        activeSearchIndex = 0
    }

    func ensureMessageLoadedForJump(_ message: ChatMessage) -> String {
        if !messages.contains(where: { $0.id == message.id }) {
            upsertMessage(message)
        }
        return message.id
    }

    func stepSearch(delta: Int) -> String? {
        guard !searchResults.isEmpty else { return nil }
        let count = searchResults.count
        activeSearchIndex = (activeSearchIndex + delta + count) % count
        return ensureMessageLoadedForJump(searchResults[activeSearchIndex])
    }

    func readSummary(for message: ChatMessage, at index: Int, indexById: [String: Int]) -> MessageReadSummary? {
        guard let myId = appState.currentUser?.id,
              message.senderId == myId,
              message.deliveryState != .sending,
              message.deliveryState != .failed else { return nil }
        let totalFromParticipants = participants.filter { $0.userId != myId }.count
        let total = max(totalFromParticipants, isDirect ? 1 : max(0, (chat?.memberCount ?? 1) - 1))
        var count = 0
        for (uid, readMsgId) in readReceipts where uid != myId {
            if let readIdx = indexById[readMsgId], readIdx >= index {
                count += 1
            }
        }
        return MessageReadSummary(readCount: min(count, max(total, count)), totalRecipients: max(total, count))
    }

    func messageIndexMap() -> [String: Int] {
        var map: [String: Int] = [:]
        map.reserveCapacity(messages.count)
        for (idx, msg) in messages.enumerated() {
            map[msg.id] = idx
        }
        return map
    }

    func fetchReadReceipts(for messageId: String) async throws -> MessageReadDetails {
        try await appState.api.getMessageReadReceipts(token: appState.token, chatId: roomId, messageId: messageId)
    }

    func markLatestReadIfAtBottom() {
        guard !isScrolledUp else { return }
        sendReadReceiptForLatest()
    }

    // MARK: - Private WS Handlers

    private func handleFrame(_ frame: ChatServerFrame) {
        switch frame {
        case let .authOK(_, members, participants, receipts, statuses):
            self.members = members
            self.participants = participants
            var nextReceipts = readReceipts
            for r in receipts {
                nextReceipts[r.userId] = r.messageId
                if let readAt = r.readAt { readTimestamps[r.userId] = readAt }
            }
            readReceipts = nextReceipts
            for s in statuses { appState.userStatuses[s.userId] = s.status }
            isReplayingHistory = true
            replayBuffer.removeAll(keepingCapacity: true)
            if !isScrolledUp { sendReadReceiptForLatest() }

        case let .authFail(reason):
            isReplayingHistory = false
            replayBuffer.removeAll()
            if reason.contains("锁") || reason.lowercased().contains("lock") {
                Task { await refreshLockStatus() }
            }

        case .historyComplete:
            isReplayingHistory = false
            if !replayBuffer.isEmpty {
                let batch = replayBuffer
                replayBuffer.removeAll()
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    mergeMessages(batch)
                }
                persistRoomCache()
            }
            if !isScrolledUp { sendReadReceiptForLatest() }

        case let .broadcast(b):
            let msg = b.toMessage(roomId: roomId)
            if isReplayingHistory {
                replayBuffer.append(msg)
                return
            }
            let isNew = !messages.contains(where: { $0.id == msg.id })
            upsertMessage(msg)
            persistRoomCache()
            appState.applyLatestLocalMessage(msg, in: roomId)
            if let sid = msg.senderId {
                typingTimers[sid]?.cancel()
                typingTimers.removeValue(forKey: sid)
                typingUsers.removeValue(forKey: sid)
                liveTyping.removeValue(forKey: sid)
            }
            if msg.senderId != appState.currentUser?.id {
                if isNew && isScrolledUp {
                    unreadWhileScrolledUp += 1
                } else if !isScrolledUp {
                    sendReadReceipt(messageId: msg.id)
                }
            }

        case let .readReceipt(userId, _, messageId, readAt):
            readReceipts[userId] = messageId
            if let readAt { readTimestamps[userId] = readAt }

        case let .messageRecalled(messageId, recalledAt):
            if let idx = messages.firstIndex(where: { $0.id == messageId }) {
                messages[idx].recalledAt = recalledAt
                messages[idx].content = ""
                messages[idx].attachment = nil
            }

        case let .messagesDeleted(ids):
            let idSet = Set(ids)
            messages.removeAll { idSet.contains($0.id) }

        case let .messageEdited(messageId, content, editedAt):
            if let idx = messages.firstIndex(where: { $0.id == messageId }) {
                messages[idx].content = content
                messages[idx].editedAt = editedAt
            }

        case let .reactionChanged(messageId, emoji, userId, active):
            guard let idx = messages.firstIndex(where: { $0.id == messageId }) else { return }
            var list = messages[idx].reactions
            if let rIdx = list.firstIndex(where: { $0.emoji == emoji }) {
                if active {
                    if !list[rIdx].userIds.contains(userId) { list[rIdx].userIds.append(userId) }
                } else {
                    list[rIdx].userIds.removeAll { $0 == userId }
                    if list[rIdx].userIds.isEmpty { list.remove(at: rIdx) }
                }
            } else if active {
                list.append(MessageReaction(emoji: emoji, userIds: [userId]))
            }
            messages[idx].reactions = list

        case let .typing(userId, username, action, content):
            guard let uid = userId, uid != appState.currentUser?.id else { return }
            let text = content ?? ""
            if action == "cancel" || (action == "typing" && text.isEmpty && content != nil) {
                typingTimers[uid]?.cancel()
                typingTimers.removeValue(forKey: uid)
                typingUsers.removeValue(forKey: uid)
                liveTyping.removeValue(forKey: uid)
                return
            }
            let name = username ?? "对方"
            typingUsers[uid] = name
            liveTyping[uid] = LiveTypingState(userId: uid, username: name, action: action, content: text)
            typingTimers[uid]?.cancel()
            typingTimers[uid] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(6.0))
                if !Task.isCancelled {
                    self?.typingUsers.removeValue(forKey: uid)
                    self?.liveTyping.removeValue(forKey: uid)
                }
            }

        case let .presence(members, participants):
            self.members = members
            self.participants = participants

        case let .userStatus(userId, status):
            appState.userStatuses[userId] = status

        case let .chatUpdated(updatedChat):
            appState.chatsById[updatedChat.id] = updatedChat
            if updatedChat.isLocked != nil {
                Task { await refreshLockStatus() }
            }
            Task { await appState.refreshConversations() }

        case .pinsChanged:
            Task { await refreshPins() }

        case let .linkPreviewUpdated(messageId, preview):
            if let idx = messages.firstIndex(where: { $0.id == messageId }) {
                messages[idx].linkPreview = preview
            }

        case let .voiceListened(messageId):
            if let idx = messages.firstIndex(where: { $0.id == messageId }) {
                messages[idx].voice?.listened = true
            }

        case let .aiInsight(insight):
            pushInsight(insight)

        case .unknown:
            break
        }
    }

    func loadActiveInsights() async {
        guard !appState.token.isEmpty else { return }
        if let list = try? await appState.api.listChatInsights(roomId: roomId, token: appState.token) {
            activeInsights = list
        }
    }

    func pushInsight(_ insight: ChatAIInsight) {
        if activeInsights.contains(where: { $0.id == insight.id }) { return }
        activeInsights.insert(insight, at: 0)
        if activeInsights.count > 8 { activeInsights = Array(activeInsights.prefix(8)) }
    }

    func dismissInsight(_ insightId: String) async {
        activeInsights.removeAll { $0.id == insightId }
        guard !appState.token.isEmpty else { return }
        try? await appState.api.dismissChatInsight(roomId: roomId, insightId: insightId, token: appState.token)
    }

    private func sendReadReceiptForLatest() {
        guard let last = messages.last(where: { $0.deliveryState != .sending && $0.deliveryState != .failed }) else { return }
        sendReadReceipt(messageId: last.id)
    }

    private func sendReadReceipt(messageId: String) {
        socket.sendJSON(["type": "read", "message_id": messageId])
        appState.markConversationReadLocally(roomId)
    }

    private func rebuildTimelineRows() {
        let count = messages.count
        guard count > 0 else {
            if !timelineRows.isEmpty { timelineRows = [] }
            return
        }
        let myId = appState.currentUser?.id ?? ""
        let direct = isDirect
        let totalFromParticipants = participants.reduce(0) { $0 + ($1.userId != myId ? 1 : 0) }
        let baseTotal = max(totalFromParticipants, direct ? 1 : max(0, (chat?.memberCount ?? 1) - 1))

        var indexById: [String: Int] = [:]
        indexById.reserveCapacity(count)
        var dayKeys: [String] = []
        dayKeys.reserveCapacity(count)
        for idx in 0..<count {
            let m = messages[idx]
            indexById[m.id] = idx
            dayKeys.append(DateFormatting.dayKey(m.createdAt))
        }

        // Precompute how many other readers have read up to each index in O(N + R).
        var readerIndices: [Int] = []
        readerIndices.reserveCapacity(readReceipts.count)
        for (uid, readMsgId) in readReceipts where uid != myId {
            if let rIdx = indexById[readMsgId] {
                readerIndices.append(rIdx)
            }
        }

        var rows: [ChatTimelineRow] = []
        rows.reserveCapacity(count)
        for idx in 0..<count {
            let msg = messages[idx]
            let dayKey = dayKeys[idx]
            let prev = idx > 0 ? messages[idx - 1] : nil
            let next = idx + 1 < count ? messages[idx + 1] : nil
            let showDayPill = idx == 0 || dayKeys[idx - 1] != dayKey
            let samePrevSender = !showDayPill && prev?.senderId == msg.senderId && prev?.sender == msg.sender
            let sameNextSender = next != nil && dayKeys[idx + 1] == dayKey && next?.senderId == msg.senderId && next?.sender == msg.sender
            let isMine = !myId.isEmpty && msg.senderId == myId

            var summary: MessageReadSummary? = nil
            if isMine && msg.deliveryState != .sending && msg.deliveryState != .failed {
                var readCount = 0
                for rIdx in readerIndices where rIdx >= idx {
                    readCount += 1
                }
                let denom = max(baseTotal, readCount)
                summary = MessageReadSummary(readCount: min(readCount, denom), totalRecipients: denom)
            }

            rows.append(ChatTimelineRow(
                index: idx,
                message: msg,
                isOutgoing: isMine,
                showDayPill: showDayPill,
                dayLabel: showDayPill ? DateFormatting.daySectionLabel(msg.createdAt) : "",
                showSenderHeader: !samePrevSender,
                showTail: !sameNextSender,
                samePrevSender: samePrevSender,
                timeText: DateFormatting.messageTime(msg.createdAt),
                readSummary: summary,
                isPinned: pinnedMessageIds.contains(msg.id),
                isHighlighted: highlightedMessageId == msg.id
            ))
        }
        timelineRows = rows
    }

    private func mergeMessages(_ incoming: [ChatMessage]) {
        guard !incoming.isEmpty else { return }
        var copy = messages
        for msg in incoming {
            if let cid = msg.clientMessageId?.lowercased(),
               let optIdx = copy.firstIndex(where: {
                   $0.clientMessageId?.lowercased() == cid || $0.id.lowercased() == cid
               }) {
                copy[optIdx] = msg
                continue
            }
            if let idx = copy.firstIndex(where: { $0.id == msg.id }) {
                copy[idx] = msg
                continue
            }
            copy.append(msg)
        }
        copy.sort { a, b in
            if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
            return a.id < b.id
        }
        messages = copy
    }

    private func upsertMessage(_ incoming: ChatMessage, sortAfter: Bool = true) {
        if let cid = incoming.clientMessageId?.lowercased(),
           let optIdx = messages.firstIndex(where: {
               $0.clientMessageId?.lowercased() == cid || $0.id.lowercased() == cid
           }) {
            messages[optIdx] = incoming
            return
        }
        if let idx = messages.firstIndex(where: { $0.id == incoming.id }) {
            messages[idx] = incoming
            return
        }
        messages.append(incoming)
        if sortAfter {
            messages.sort { a, b in
                if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
                return a.id < b.id
            }
        }
    }
}
