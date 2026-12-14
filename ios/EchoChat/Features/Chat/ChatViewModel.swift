import Foundation
import Observation
import SwiftUI
import UIKit

@Observable
final class ChatViewModel {
    let roomId: String
    private let appState: AppState
    private let socket = ChatSocket()
    private let uploader = AttachmentUploader()

    var messages: [ChatMessage] = []
    var pins: [ChatPin] = []
    var members: [ChatMember] = []
    var participants: [ChatMember] = []
    var readReceipts: [String: String] = [:] // userId -> lastReadMessageId
    var lockStatus: GroupLockStatus?

    var connectionState: SocketConnectionState = .idle
    var isLoadingInitial = true
    var isLoadingOlder = false
    var hasMoreHistory = true
    var typingUsers: [String: String] = [:] // userId -> username

    var draftText: String = ""
    var replyTarget: ChatMessage?
    var editingTarget: ChatMessage?

    var uploadProgress: Double?
    var uploadFileName: String?

    var isSearchPresented = false
    var searchQuery = ""
    var searchResults: [ChatMessage] = []
    var isSearching = false
    var highlightedMessageId: String?

    private var typingTimers: [String: Task<Void, Never>] = [:]
    private var lastTypingSentAt: Date = .distantPast
    private var isStarted = false

    init(roomId: String, appState: AppState = .shared) {
        self.roomId = roomId
        self.appState = appState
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
        !isDirect && (lockStatus?.canLock ?? false)
    }

    var canUnlockGroup: Bool {
        !isDirect && (lockStatus?.canUnlock ?? false)
    }

    var subtitle: String {
        if !typingUsers.isEmpty {
            let names = typingUsers.values.sorted().prefix(2).joined(separator: "、")
            return "\(names) 正在输入…"
        }
        if isLocked {
            return "群组已锁定"
        }
        switch connectionState {
        case .connecting:
            return "连接中…"
        case .reconnecting:
            return "正在重新连接…"
        case .failed:
            return "连接断开"
        default:
            break
        }
        if isDirect, let peerId = conversation?.peer?.id, let status = appState.userStatuses[peerId] {
            let text = status.localizedText
            if !text.isEmpty { return text }
        }
        if !isDirect {
            let total = max(participants.count, chat?.memberCount ?? 0)
            let online = members.count
            if total > 0 {
                return online > 0 ? "\(total) 位成员 · \(online) 人在线" : "\(total) 位成员"
            }
        }
        return "在线"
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
        socket.disconnect()
        for t in typingTimers.values { t.cancel() }
        typingTimers.removeAll()
        if appState.activeChatId == roomId {
            appState.activeChatId = nil
        }
        VoiceManager.shared.stopPlayback()
    }

    func loadInitialHistory() async {
        isLoadingInitial = messages.isEmpty
        defer { isLoadingInitial = false }
        do {
            let loaded = try await appState.api.listMessages(token: appState.token, chatId: roomId, limit: 50)
            mergeMessages(loaded)
            hasMoreHistory = loaded.count >= 50
            sendReadReceiptForLatest()
        } catch {
            // Keep WS-loaded messages if any.
        }
    }

    func loadOlderHistory() async {
        guard !isLoadingOlder, hasMoreHistory, let oldest = messages.first else { return }
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        do {
            let older = try await appState.api.listMessages(token: appState.token, chatId: roomId, before: oldest.id, limit: 50)
            if older.isEmpty {
                hasMoreHistory = false
            } else {
                mergeMessages(older)
                hasMoreHistory = older.count >= 50
            }
        } catch {
            appState.showToast("加载历史消息失败")
        }
    }

    func refreshPins() async {
        if let loaded = try? await appState.api.listPins(token: appState.token, chatId: roomId) {
            pins = loaded
        }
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
            appState.showToast(locked ? "已一键锁定群组（仅群主可解锁）" : "群组已解锁，恢复正常聊天")
            await appState.refreshConversations()
            if !locked {
                socket.connect(roomId: roomId, token: appState.token)
                await loadInitialHistory()
            }
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription)
        }
    }

    // MARK: - Sending & Actions

    func notifyTypingIfNeeded() {
        guard !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let now = Date()
        guard now.timeIntervalSince(lastTypingSentAt) >= 2.5 else { return }
        lastTypingSentAt = now
        socket.sendJSON(["type": "typing", "content": "", "action": "typing"])
    }

    func sendTextOrSaveEdit() {
        let content = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }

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
            appState.showToast("连接中，请稍后重试")
        }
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
            draftText = ""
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
                appState.showToast("已取消置顶")
            } else {
                try await appState.api.pinMessage(token: appState.token, chatId: roomId, messageId: message.id)
                appState.showToast("已置顶消息")
            }
            await refreshPins()
        } catch {
            appState.showToast(error.localizedDescription)
        }
    }

    func saveToFavorites(_ message: ChatMessage) async {
        do {
            try await appState.api.saveMessageToFavorites(token: appState.token, messageId: message.id)
            Haptics.success()
            appState.showToast("已保存到收藏夹")
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription)
        }
    }

    func uploadPhoto(_ image: UIImage, caption: String = "") async {
        guard let jpegData = AttachmentUploader.compressPhoto(image) else {
            appState.showToast("无法读取图片数据")
            return
        }
        let name = "IMG_\(Int(Date().timeIntervalSince1970)).jpg"
        await uploadData(jpegData, fileName: name, mimeType: "image/jpeg", caption: caption)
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
            await uploadData(data, fileName: fileName, mimeType: mimeType, caption: "")
        } catch {
            Haptics.error()
            appState.showToast("读取文件失败：\(error.localizedDescription)")
        }
    }

    func uploadData(_ data: Data, fileName: String, mimeType: String, caption: String) async {
        uploadFileName = fileName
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
            appState.showToast("上传失败：\(error.localizedDescription)")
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
            appState.showToast("发送语音失败：\(error.localizedDescription)")
        }
    }

    func runSearch() async {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            searchResults = []
            return
        }
        isSearching = true
        defer { isSearching = false }
        searchResults = (try? await appState.api.searchMessages(token: appState.token, chatId: roomId, query: q)) ?? []
    }

    func isMessageReadByPeer(_ message: ChatMessage) -> Bool {
        guard let myId = appState.currentUser?.id, message.senderId == myId else { return false }
        guard let msgIndex = messages.firstIndex(where: { $0.id == message.id }) else { return false }
        for (uid, readMsgId) in readReceipts where uid != myId {
            if let readIdx = messages.firstIndex(where: { $0.id == readMsgId }), readIdx >= msgIndex {
                return true
            }
        }
        return false
    }

    // MARK: - Private WS Handlers

    private func handleFrame(_ frame: ChatServerFrame) {
        switch frame {
        case let .authOK(_, members, participants, receipts, statuses):
            self.members = members
            self.participants = participants
            for r in receipts { readReceipts[r.userId] = r.messageId }
            for s in statuses { appState.userStatuses[s.userId] = s.status }
            sendReadReceiptForLatest()

        case let .authFail(reason):
            if reason.contains("锁") || reason.lowercased().contains("lock") {
                Task { await refreshLockStatus() }
            }

        case .historyComplete:
            sendReadReceiptForLatest()

        case let .broadcast(b):
            let msg = b.toMessage(roomId: roomId)
            upsertMessage(msg)
            appState.applyLatestLocalMessage(msg, in: roomId)
            if msg.senderId != appState.currentUser?.id {
                sendReadReceipt(messageId: msg.id)
            }

        case let .readReceipt(userId, _, messageId):
            readReceipts[userId] = messageId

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

        case let .typing(userId, username, _):
            guard let uid = userId, uid != appState.currentUser?.id, let name = username else { return }
            typingUsers[uid] = name
            typingTimers[uid]?.cancel()
            typingTimers[uid] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3.5))
                if !Task.isCancelled {
                    self?.typingUsers.removeValue(forKey: uid)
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

        case .unknown:
            break
        }
    }

    private func sendReadReceiptForLatest() {
        guard let last = messages.last(where: { $0.deliveryState != .sending && $0.deliveryState != .failed }) else { return }
        sendReadReceipt(messageId: last.id)
    }

    private func sendReadReceipt(messageId: String) {
        socket.sendJSON(["type": "read", "message_id": messageId])
        appState.markConversationReadLocally(roomId)
    }

    private func mergeMessages(_ incoming: [ChatMessage]) {
        for msg in incoming {
            upsertMessage(msg, sortAfter: false)
        }
        messages.sort { a, b in
            if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
            return a.id < b.id
        }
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
