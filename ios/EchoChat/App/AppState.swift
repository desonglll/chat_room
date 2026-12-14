import Foundation
import Observation
import SwiftUI
import UIKit
import UserNotifications

enum NotificationDetailLevel: String, CaseIterable, Identifiable {
    case full
    case senderOnly = "sender_only"
    case minimal

    var id: String { rawValue }

    var label: String {
        switch self {
        case .full: "显示发送者与消息内容"
        case .senderOnly: "仅显示发送者"
        case .minimal: "仅提示有新消息"
        }
    }

    var description: String {
        switch self {
        case .full: "通知将展示发送者/群名与消息预览（已锁定群组永不推送）"
        case .senderOnly: "隐藏正文内容，仅提示来自哪位联系人或群组"
        case .minimal: "最高隐私保护，锁屏仅显示「收到一条新消息」"
        }
    }
}

@Observable
final class AppState {
    static let shared = AppState()

    let api = APIClient()
    let accountSocket = AccountSocket()

    var isBootstrapping = true
    var token: String = ""
    var currentUser: User?

    var conversations: [ConversationSummary] = []
    var chatsById: [String: Chat] = [:]
    var friends: [SocialUser] = []
    var friendRequests: [FriendRequestView] = []
    var outgoingFriendRequests: [FriendRequestView] = []
    var groupInvitations: [PendingGroupInvitation] = []
    var userStatuses: [String: UserStatus] = [:]
    var isLoadingChats = false

    var pendingSocialCount: Int {
        friendRequests.count + groupInvitations.count
    }

    // Navigation & routing
    var selectedTab: Int = 0
    var navigationPath = NavigationPath()
    var activeChatId: String?

    // Appearance, UX & push
    var appearance: EchoAppearance {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "echo.appearance") }
    }
    var accent: EchoAccent {
        didSet { UserDefaults.standard.set(accent.rawValue, forKey: "echo.accent") }
    }
    var hapticsEnabled: Bool {
        didSet { UserDefaults.standard.set(hapticsEnabled, forKey: "echo.hapticsEnabled") }
    }
    var compressPhotosByDefault: Bool {
        didSet { UserDefaults.standard.set(compressPhotosByDefault, forKey: "echo.compressPhotos") }
    }
    var pushDetailLevel: NotificationDetailLevel {
        didSet {
            UserDefaults.standard.set(pushDetailLevel.rawValue, forKey: "echo.pushDetail")
            Task { await syncPushDetailLevel() }
        }
    }
    var apnsDeviceToken: String?
    var pushServerEnabled: Bool = false

    // Per-room unsent drafts & in-memory timeline caches (eliminates enter-chat flicker)
    var draftsByRoomId: [String: String] = [:]
    var cachedMessagesByRoomId: [String: [ChatMessage]] = [:]
    var cachedPinsByRoomId: [String: [ChatPin]] = [:]

    // Tactile toast & interactive in-app message banner
    var toast: ToastPayload?
    var inAppBanner: InAppBannerPayload?
    private var toastTask: Task<Void, Never>?
    private var bannerTask: Task<Void, Never>?

    var isAuthenticated: Bool { !token.isEmpty && currentUser != nil }

    var totalUnreadCount: Int {
        conversations
            .filter { !$0.preferences.isArchived && !$0.preferences.isMuted }
            .reduce(0) { $0 + max(0, $1.unreadCount) }
    }

    private init() {
        self.appearance = EchoAppearance(rawValue: UserDefaults.standard.string(forKey: "echo.appearance") ?? "") ?? .system
        self.accent = EchoAccent(rawValue: UserDefaults.standard.string(forKey: "echo.accent") ?? "") ?? .telegramBlue
        self.hapticsEnabled = (UserDefaults.standard.object(forKey: "echo.hapticsEnabled") as? Bool) ?? true
        self.compressPhotosByDefault = (UserDefaults.standard.object(forKey: "echo.compressPhotos") as? Bool) ?? true
        self.pushDetailLevel = NotificationDetailLevel(rawValue: UserDefaults.standard.string(forKey: "echo.pushDetail") ?? "") ?? .full
        self.draftsByRoomId = (UserDefaults.standard.dictionary(forKey: "echo.drafts") as? [String: String]) ?? [:]

        accountSocket.onFrame = { [weak self] frame in
            self?.handleAccountFrame(frame)
        }
        accountSocket.onReconnected = { [weak self] in
            Task { await self?.refreshConversations() }
        }
    }

    func bootstrap() async {
        isBootstrapping = true
        defer { isBootstrapping = false }
        if let savedToken = KeychainStore.get("auth_token"), !savedToken.isEmpty {
            do {
                let me = try await api.currentUser(token: savedToken)
                token = savedToken
                currentUser = me
                await afterSignIn()
            } catch APIError.unauthorized {
                KeychainStore.remove("auth_token")
                token = ""
                currentUser = nil
            } catch {
                // Keep token if offline; allow retry.
                token = savedToken
            }
        }
    }

    func signIn(session: AuthSession) async {
        token = session.token
        currentUser = session.user
        KeychainStore.set(session.token, for: "auth_token")
        Haptics.success()
        await afterSignIn()
    }

    func signOut() async {
        let currentToken = token
        let deviceTok = apnsDeviceToken
        accountSocket.stop()
        if !currentToken.isEmpty {
            if let deviceTok { await api.unregisterAPNsToken(token: currentToken, deviceToken: deviceTok) }
            await api.logout(token: currentToken)
        }
        KeychainStore.remove("auth_token")
        token = ""
        currentUser = nil
        conversations = []
        chatsById = [:]
        friends = []
        friendRequests = []
        outgoingFriendRequests = []
        groupInvitations = []
        navigationPath = NavigationPath()
        activeChatId = nil
        draftsByRoomId = [:]
        cachedMessagesByRoomId = [:]
        cachedPinsByRoomId = [:]
        clearDiskRoomCaches()
        UserDefaults.standard.removeObject(forKey: "echo.drafts")
        try? await UNUserNotificationCenter.current().setBadgeCount(0)
    }

    private func afterSignIn() async {
        accountSocket.start(token: token)
        await refreshConversations()
        // Run secondary startup tasks in the background so MainTabView appears immediately without splash delay.
        Task { await self.refreshContacts() }
        Task { await self.setupPushNotifications() }
    }

    func loadCachedMessages(for roomId: String) -> [ChatMessage] {
        if let mem = cachedMessagesByRoomId[roomId], !mem.isEmpty {
            return mem
        }
        let url = roomCacheURL(for: roomId)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([ChatMessage].self, from: data),
              !decoded.isEmpty else {
            return []
        }
        cachedMessagesByRoomId[roomId] = decoded
        return decoded
    }

    func saveCachedMessages(_ messages: [ChatMessage], for roomId: String) {
        let trimmed = Array(messages.suffix(50))
        cachedMessagesByRoomId[roomId] = trimmed
        let url = roomCacheURL(for: roomId)
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(trimmed) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func roomCacheURL(for roomId: String) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let folder = dir.appendingPathComponent("EchoRoomCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(roomId).json")
    }

    private func clearDiskRoomCaches() {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let folder = dir.appendingPathComponent("EchoRoomCache", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
    }

    func refreshConversations() async {
        guard !token.isEmpty else { return }
        isLoadingChats = conversations.isEmpty
        defer { isLoadingChats = false }
        do {
            async let convs = api.listConversations(token: token)
            async let chats = api.listChats(token: token)
            let (loadedConvs, loadedChats) = try await (convs, chats)
            var chatMap: [String: Chat] = [:]
            for c in loadedChats { chatMap[c.id] = c }
            chatsById = chatMap
            conversations = sortConversations(loadedConvs)
            syncAppBadge()
        } catch APIError.unauthorized {
            await signOut()
        } catch {
            // Retain existing list when temporarily offline.
        }
    }

    func refreshContacts() async {
        guard !token.isEmpty else { return }
        do {
            async let f = api.listFriends(token: token)
            async let inReqs = api.listFriendRequests(token: token, direction: "incoming")
            async let outReqs = api.listFriendRequests(token: token, direction: "outgoing")
            async let invites = try? api.listMyInvitations(token: token)
            async let statuses = api.friendStatuses(token: token)
            let (loadedFriends, loadedIn, loadedOut, loadedInvites, loadedStatuses) = try await (f, inReqs, outReqs, invites, statuses)
            friends = loadedFriends
            friendRequests = loadedIn
            outgoingFriendRequests = loadedOut
            groupInvitations = loadedInvites ?? []
            for entry in loadedStatuses { userStatuses[entry.userId] = entry.status }
        } catch {
            // Non-fatal.
        }
    }

    func openChat(roomId: String) {
        selectedTab = 0
        if activeChatId == roomId { return }
        navigationPath = NavigationPath()
        navigationPath.append(roomId)
    }

    func setDraft(_ text: String, for roomId: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if draftsByRoomId.removeValue(forKey: roomId) != nil {
                UserDefaults.standard.set(draftsByRoomId, forKey: "echo.drafts")
            }
        } else if draftsByRoomId[roomId] != text {
            draftsByRoomId[roomId] = text
            UserDefaults.standard.set(draftsByRoomId, forKey: "echo.drafts")
        }
    }

    func showToast(_ message: String, icon: String = "checkmark.circle.fill", tint: Color? = nil) {
        toastTask?.cancel()
        let resolvedTint = tint ?? accent.color
        withAnimation(.spring(response: 0.3, dampingFraction: 0.88)) {
            toast = ToastPayload(message: message, icon: icon, tint: resolvedTint)
        }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.3))
            if !Task.isCancelled {
                dismissToast()
            }
        }
    }

    func dismissToast() {
        toastTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) {
            toast = nil
        }
    }

    func showInAppBanner(_ payload: InAppBannerPayload) {
        bannerTask?.cancel()
        Haptics.soft()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            inAppBanner = payload
        }
        bannerTask = Task {
            try? await Task.sleep(for: .seconds(4.0))
            if !Task.isCancelled {
                dismissInAppBanner()
            }
        }
    }

    func dismissInAppBanner() {
        bannerTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) {
            inAppBanner = nil
        }
    }

    func handleForegroundResume() {
        guard isAuthenticated else { return }
        accountSocket.reconnectNow()
        Task {
            await refreshConversations()
            await refreshContacts()
        }
    }

    // MARK: - APNs Push

    func setupPushNotifications() async {
        if let cfg = try? await api.pushConfig() {
            pushServerEnabled = cfg.enabled && (cfg.apnsEnabled ?? true)
        }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            if granted { UIApplication.shared.registerForRemoteNotifications() }
        } else if settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional {
            UIApplication.shared.registerForRemoteNotifications()
        }
        await registerAPNsIfReady()
    }

    func didReceiveAPNsToken(_ hexToken: String) {
        apnsDeviceToken = hexToken
        Task { await registerAPNsIfReady() }
    }

    private func registerAPNsIfReady() async {
        guard !token.isEmpty, let deviceToken = apnsDeviceToken, !deviceToken.isEmpty else { return }
        try? await api.registerAPNsToken(token: token, deviceToken: deviceToken, detailLevel: pushDetailLevel.rawValue)
    }

    private func syncPushDetailLevel() async {
        guard !token.isEmpty, let deviceToken = apnsDeviceToken, !deviceToken.isEmpty else { return }
        try? await api.updateAPNsDetailLevel(token: token, deviceToken: deviceToken, detailLevel: pushDetailLevel.rawValue)
    }

    // MARK: - Live Account Socket Handling

    private func handleAccountFrame(_ frame: AccountServerFrame) {
        switch frame {
        case let .newMessage(event):
            if let idx = conversations.firstIndex(where: { $0.roomId == event.roomId }) {
                var row = conversations[idx]
                row.lastActivityAt = event.timestamp
                row.lastMessage = ConversationLastMessage(
                    messageId: event.messageId,
                    senderId: event.senderId,
                    sender: event.sender,
                    content: event.content,
                    attachmentFileName: event.attachmentFileName,
                    mediaKind: event.mediaKind,
                    recalled: false,
                    createdAt: event.timestamp
                )
                if activeChatId != event.roomId {
                    row.unreadCount += 1
                    scheduleLocalNotificationIfNeeded(event: event, row: row)
                    if UIApplication.shared.applicationState == .active,
                       !row.preferences.isMuted,
                       !row.locked,
                       event.senderId != currentUser?.id {
                        let bannerTitle: String
                        let bannerBody: String
                        switch pushDetailLevel {
                        case .full:
                            bannerTitle = event.conversationKind == "direct" ? event.sender : row.displayTitle
                            let text = event.content.isEmpty ? (event.attachmentFileName ?? "[新消息]") : event.content
                            bannerBody = event.conversationKind == "direct" ? text : "\(event.sender): \(text)"
                        case .senderOnly:
                            bannerTitle = event.conversationKind == "direct" ? event.sender : row.displayTitle
                            bannerBody = "发来一条新消息"
                        case .minimal:
                            bannerTitle = "Echo Chat"
                            bannerBody = "你有一条新消息"
                        }
                        showInAppBanner(InAppBannerPayload(
                            roomId: event.roomId,
                            title: bannerTitle,
                            body: bannerBody,
                            avatarEmoji: row.avatarEmoji,
                            seed: row.roomId
                        ))
                    }
                }
                conversations[idx] = row
                conversations = sortConversations(conversations)
                syncAppBadge()
            } else {
                Task { await refreshConversations() }
            }
        case let .unreadCounts(items):
            var hasUnknown = false
            for entry in items {
                if let idx = conversations.firstIndex(where: { $0.roomId == entry.roomId }) {
                    conversations[idx].unreadCount = entry.unreadCount
                    if let locked = entry.isLocked {
                        conversations[idx].isLocked = locked
                        conversations[idx].lockScope = entry.lockScope
                    }
                } else if entry.membershipStatus == "active" {
                    hasUnknown = true
                }
            }
            syncAppBadge()
            if hasUnknown { Task { await refreshConversations() } }
        case .signal:
            Task {
                await refreshConversations()
                await refreshContacts()
            }
        }
    }

    private func scheduleLocalNotificationIfNeeded(event: AccountMessageEvent, row: ConversationSummary) {
        guard !row.preferences.isMuted, !row.locked else { return }
        let content = UNMutableNotificationContent()
        switch pushDetailLevel {
        case .full:
            content.title = event.conversationKind == "direct" ? event.sender : event.conversationTitle
            let bodyText = event.content.isEmpty ? (event.attachmentFileName ?? "发送了一条新消息") : event.content
            content.body = event.conversationKind == "direct" ? bodyText : "\(event.sender): \(bodyText)"
        case .senderOnly:
            content.title = event.conversationKind == "direct" ? event.sender : event.conversationTitle
            content.body = "发来一条新消息"
        case .minimal:
            content.title = "Echo Chat"
            content.body = "你有一条新消息"
        }
        content.sound = .default
        content.threadIdentifier = "chat:\(event.roomId)"
        content.userInfo = ["room_id": event.roomId]
        let req = UNNotificationRequest(identifier: "msg-\(event.messageId)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    func applyLatestLocalMessage(_ msg: ChatMessage, in roomId: String) {
        guard let idx = conversations.firstIndex(where: { $0.roomId == roomId }) else { return }
        var row = conversations[idx]
        row.lastActivityAt = msg.createdAt
        let mediaKind: String? = if msg.voice != nil {
            "voice"
        } else if let att = msg.attachment {
            att.isImage ? "photo" : (att.isVideo ? "video" : "file")
        } else {
            nil
        }
        row.lastMessage = ConversationLastMessage(
            messageId: msg.id,
            senderId: msg.senderId,
            sender: msg.sender,
            content: msg.content,
            attachmentFileName: msg.attachment?.fileName,
            mediaKind: mediaKind,
            recalled: msg.isRecalled,
            createdAt: msg.createdAt
        )
        conversations[idx] = row
        conversations = sortConversations(conversations)
    }

    func markConversationReadLocally(_ roomId: String) {
        if let idx = conversations.firstIndex(where: { $0.roomId == roomId }), conversations[idx].unreadCount > 0 {
            conversations[idx].unreadCount = 0
            syncAppBadge()
        }
        clearDeliveredNotifications(for: roomId)
    }

    func clearDeliveredNotifications(for roomId: String) {
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { list in
            let ids = list
                .filter { $0.request.content.threadIdentifier == "chat:\(roomId)" }
                .map(\.request.identifier)
            if !ids.isEmpty {
                center.removeDeliveredNotifications(withIdentifiers: ids)
            }
        }
    }

    func syncAppBadge() {
        let count = totalUnreadCount
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(count) }
    }

    func sortConversations(_ list: [ConversationSummary]) -> [ConversationSummary] {
        list.sorted { a, b in
            if a.preferences.isPinned != b.preferences.isPinned {
                return a.preferences.isPinned
            }
            return a.lastActivityAt > b.lastActivityAt
        }
    }
}
