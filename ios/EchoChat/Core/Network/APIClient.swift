import Foundation

nonisolated enum APIError: LocalizedError, Sendable {
    case invalidURL
    case unauthorized
    case httpStatus(Int, String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "服务器地址无效"
        case .unauthorized:
            return "登录状态已过期，请重新登录"
        case let .httpStatus(code, message):
            return message.isEmpty ? "请求失败 (\(code))" : message
        case let .decoding(detail):
            return "数据解析失败：\(detail)"
        }
    }
}

nonisolated struct APIClient: Sendable {
    let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - Low-level HTTP

    func requestData(
        method: String,
        path: String,
        token: String? = nil,
        query: [(String, String)] = [],
        body: Data? = nil,
        contentType: String? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        guard var components = URLComponents(string: EchoConfig.serverOrigin + path) else {
            throw APIError.invalidURL
        }
        if !query.isEmpty {
            components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        }
        guard let url = components.url else { throw APIError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 30
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.httpBody = body
            req.setValue(contentType ?? "application/json", forHTTPHeaderField: "Content-Type")
        }
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.httpStatus(0, "无效的服务器响应")
        }
        if http.statusCode == 401 {
            throw APIError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            let msg = Self.extractErrorMessage(from: data)
            throw APIError.httpStatus(http.statusCode, msg)
        }
        return (data, http)
    }

    func json<T: Decodable>(
        _ method: String,
        path: String,
        token: String? = nil,
        query: [(String, String)] = [],
        body: (any Encodable)? = nil
    ) async throws -> T {
        let encodedBody = try body.map { try JSONEncoder().encode($0) }
        let (data, _) = try await requestData(
            method: method,
            path: path,
            token: token,
            query: query,
            body: encodedBody,
            contentType: encodedBody != nil ? "application/json" : nil
        )
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.decoding(error.localizedDescription)
        }
    }

    func send(
        _ method: String,
        path: String,
        token: String? = nil,
        query: [(String, String)] = [],
        body: (any Encodable)? = nil
    ) async throws {
        let encodedBody = try body.map { try JSONEncoder().encode($0) }
        _ = try await requestData(
            method: method,
            path: path,
            token: token,
            query: query,
            body: encodedBody,
            contentType: encodedBody != nil ? "application/json" : nil
        )
    }

    private static func extractErrorMessage(from data: Data) -> String {
        struct ErrorBody: Decodable { let error: String?; let message: String? }
        if let parsed = try? JSONDecoder().decode(ErrorBody.self, from: data) {
            return parsed.error ?? parsed.message ?? ""
        }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    // MARK: - Auth & Profile

    func login(username: String, password: String) async throws -> AuthSession {
        struct Payload: Encodable { let username: String; let password: String }
        return try await json("POST", path: "/api/users/login", body: Payload(username: username, password: password))
    }

    func register(username: String, displayName: String, password: String) async throws -> AuthSession {
        struct Payload: Encodable {
            let username: String
            let display_name: String
            let password: String
        }
        return try await json(
            "POST",
            path: "/api/users/register",
            body: Payload(username: username, display_name: displayName, password: password)
        )
    }

    func logout(token: String) async {
        _ = try? await send("POST", path: "/api/users/logout", token: token)
    }

    func currentUser(token: String) async throws -> User {
        try await json("GET", path: "/api/users/me", token: token)
    }

    func updateProfile(token: String, displayName: String, signature: String, avatarEmoji: String) async throws -> User {
        struct Payload: Encodable {
            let display_name: String
            let signature: String
            let avatar_emoji: String
        }
        return try await json(
            "PATCH",
            path: "/api/users/me",
            token: token,
            body: Payload(display_name: displayName, signature: signature, avatar_emoji: avatarEmoji)
        )
    }

    func checkUsername(token: String, username: String) async throws -> UsernameCheckResponse {
        try await json("GET", path: "/api/users/username/check", token: token, query: [("username", username)])
    }

    func updateUsername(token: String, username: String) async throws -> User {
        struct Payload: Encodable { let username: String }
        return try await json("PUT", path: "/api/users/me/username", token: token, body: Payload(username: username))
    }

    func changePassword(token: String, currentPassword: String, newPassword: String) async throws {
        struct Payload: Encodable { let current_password: String; let new_password: String }
        try await send(
            "PUT",
            path: "/api/users/me/password",
            token: token,
            body: Payload(current_password: currentPassword, new_password: newPassword)
        )
    }

    // MARK: - Conversations & Chats

    func listConversations(token: String) async throws -> [ConversationSummary] {
        try await json("GET", path: "/api/conversations", token: token)
    }

    func listChats(token: String) async throws -> [Chat] {
        try await json("GET", path: "/api/chats", token: token)
    }

    func getChat(token: String, chatId: String) async throws -> Chat {
        try await json("GET", path: "/api/chats/\(chatId)", token: token)
    }

    func createGroup(
        token: String,
        title: String,
        description: String = "",
        joinPolicy: String = "open",
        memberUsernames: [String] = []
    ) async throws -> Chat {
        struct Payload: Encodable {
            let title: String
            let password: String?
            let join_policy: String
            let description: String
            let chat_type: String
            let member_usernames: [String]
        }
        return try await json(
            "POST",
            path: "/api/chats",
            token: token,
            body: Payload(
                title: title,
                password: nil,
                join_policy: joinPolicy,
                description: description,
                chat_type: "group",
                member_usernames: memberUsernames
            )
        )
    }

    func discoverChats(token: String) async throws -> [Chat] {
        try await json("GET", path: "/api/chats/discover", token: token)
    }

    func requestChatJoin(token: String, chatId: String, password: String? = nil) async throws -> ChatMembership {
        struct Payload: Encodable { let password: String? }
        return try await json("POST", path: "/api/chats/\(chatId)/join-requests", token: token, body: Payload(password: password))
    }

    func listMyInvitations(token: String) async throws -> [PendingGroupInvitation] {
        try await json("GET", path: "/api/users/me/invitations", token: token)
    }

    func declineMyInvitation(token: String, roomId: String) async throws {
        try await send("DELETE", path: "/api/users/me/invitations/\(roomId)", token: token)
    }

    func updateChatMember(token: String, chatId: String, userId: String, action: String, role: String? = nil) async throws -> ChatMembership {
        struct Payload: Encodable { let action: String; let role: String? }
        return try await json(
            "PATCH",
            path: "/api/chats/\(chatId)/members/\(userId)",
            token: token,
            body: Payload(action: action, role: role)
        )
    }

    func setChatNickname(token: String, chatId: String, nickname: String) async throws -> ChatMembership {
        struct Payload: Encodable { let nickname: String }
        return try await json("PATCH", path: "/api/chats/\(chatId)/members/me", token: token, body: Payload(nickname: nickname))
    }

    func setConversationAlias(token: String, chatId: String, alias: String) async throws {
        struct Payload: Encodable { let alias: String }
        try await send("PUT", path: "/api/conversations/\(chatId)/alias", token: token, body: Payload(alias: alias))
    }

    func listInviteLinks(token: String, chatId: String) async throws -> InviteLinksView {
        try await json("GET", path: "/api/chats/\(chatId)/invite-links", token: token)
    }

    func createInviteLink(token: String, chatId: String, title: String = "", requiresApproval: Bool = false) async throws -> InviteLink {
        struct Payload: Encodable {
            let title: String
            let expires_at: String?
            let usage_limit: Int?
            let requires_approval: Bool
        }
        return try await json(
            "POST",
            path: "/api/chats/\(chatId)/invite-links",
            token: token,
            body: Payload(title: title, expires_at: nil, usage_limit: nil, requires_approval: requiresApproval)
        )
    }

    func previewInviteLink(token: String, inviteToken: String) async throws -> InvitePreview {
        let encoded = inviteToken.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? inviteToken
        return try await json("GET", path: "/api/invite-links/\(encoded)", token: token)
    }

    func joinByInviteLink(token: String, inviteToken: String) async throws -> InviteJoinResult {
        let encoded = inviteToken.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? inviteToken
        return try await json("POST", path: "/api/invite-links/\(encoded)/join", token: token)
    }

    func updateChat(token: String, chatId: String, title: String, description: String) async throws -> Chat {
        struct Payload: Encodable { let title: String; let description: String }
        return try await json(
            "PATCH",
            path: "/api/chats/\(chatId)",
            token: token,
            body: Payload(title: title, description: description)
        )
    }

    func updateConversationPreferences(
        token: String,
        chatId: String,
        isPinned: Bool? = nil,
        isArchived: Bool? = nil,
        notificationLevel: String? = nil
    ) async throws -> ConversationPreferences {
        struct Payload: Encodable {
            let is_pinned: Bool?
            let is_archived: Bool?
            let notification_level: String?
        }
        return try await json(
            "PATCH",
            path: "/api/conversations/\(chatId)/preferences",
            token: token,
            body: Payload(is_pinned: isPinned, is_archived: isArchived, notification_level: notificationLevel)
        )
    }

    func getGroupLock(token: String, chatId: String) async throws -> GroupLockStatus {
        try await json("GET", path: "/api/chats/\(chatId)/lock", token: token)
    }

    func setGroupLock(token: String, chatId: String, locked: Bool) async throws -> GroupLockStatus {
        struct Payload: Encodable { let locked: Bool }
        return try await json("PUT", path: "/api/chats/\(chatId)/lock", token: token, body: Payload(locked: locked))
    }

    func listChatMembers(token: String, chatId: String) async throws -> [ChatMembership] {
        try await json("GET", path: "/api/chats/\(chatId)/members", token: token)
    }

    func inviteMember(token: String, chatId: String, username: String, direct: Bool = true) async throws -> ChatMembership {
        struct Payload: Encodable { let username: String; let direct: Bool }
        return try await json(
            "POST",
            path: "/api/chats/\(chatId)/invitations",
            token: token,
            body: Payload(username: username, direct: direct)
        )
    }

    func leaveChat(token: String, chatId: String) async throws {
        try await send("DELETE", path: "/api/chats/\(chatId)/members/me", token: token)
    }

    func deleteChat(token: String, chatId: String) async throws {
        try await send("DELETE", path: "/api/chats/\(chatId)", token: token)
    }

    // MARK: - Messages, Search, Pins, Files, Forward

    func listMessages(token: String, chatId: String, before: String = "", limit: Int = 50) async throws -> [ChatMessage] {
        var query = [("limit", String(limit))]
        if !before.isEmpty { query.append(("before", before)) }
        return try await json("GET", path: "/api/chats/\(chatId)/messages", token: token, query: query)
    }

    func getMessageReadReceipts(token: String, chatId: String, messageId: String) async throws -> MessageReadDetails {
        try await json("GET", path: "/api/chats/\(chatId)/messages/\(messageId)/reads", token: token)
    }

    func searchMessages(token: String, chatId: String, query text: String) async throws -> [ChatMessage] {
        try await json("GET", path: "/api/chats/\(chatId)/messages/search", token: token, query: [("q", text), ("limit", "50")])
    }

    func listPins(token: String, chatId: String) async throws -> [ChatPin] {
        try await json("GET", path: "/api/chats/\(chatId)/pins", token: token)
    }

    func pinMessage(token: String, chatId: String, messageId: String) async throws {
        try await send("POST", path: "/api/chats/\(chatId)/pins/\(messageId)", token: token)
    }

    func unpinMessage(token: String, chatId: String, messageId: String) async throws {
        try await send("DELETE", path: "/api/chats/\(chatId)/pins/\(messageId)", token: token)
    }

    func listChatFiles(token: String, chatId: String, kind: String = "media", limit: Int = 60) async throws -> ChatFilePage {
        try await json(
            "GET",
            path: "/api/chats/\(chatId)/files",
            token: token,
            query: [("kind", kind), ("limit", String(limit))]
        )
    }

    func forwardMessages(token: String, messageIds: [String], targetChatIds: [String]) async throws {
        struct Payload: Encodable { let message_ids: [String]; let target_room_ids: [String] }
        try await send(
            "POST",
            path: "/api/messages/forward",
            token: token,
            body: Payload(message_ids: messageIds, target_room_ids: targetChatIds)
        )
    }

    func sendVoice(
        token: String,
        chatId: String,
        audioData: Data,
        fileName: String,
        durationMs: Int,
        waveform: [Int],
        replyTo: String? = nil
    ) async throws -> ChatMessage {
        let boundary = "EchoVoice-\(UUID().uuidString)"
        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: audio/mp4\r\n\r\n".data(using: .utf8)!)
        body.append(audioData)
        body.append("\r\n".data(using: .utf8)!)
        appendField("waveform", waveform.map(String.init).joined(separator: ","))
        appendField("duration_ms", String(max(1, durationMs)))
        if let replyTo, !replyTo.isEmpty { appendField("reply_to", replyTo) }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)

        let (data, _) = try await requestData(
            method: "POST",
            path: "/api/chats/\(chatId)/voice",
            token: token,
            body: body,
            contentType: "multipart/form-data; boundary=\(boundary)"
        )
        return try JSONDecoder().decode(ChatMessage.self, from: data)
    }

    func markVoiceListened(token: String, messageId: String) async {
        _ = try? await send("POST", path: "/api/messages/\(messageId)/voice/listened", token: token)
    }

    // MARK: - Social / Contacts / Favorites

    func listFriends(token: String) async throws -> [SocialUser] {
        try await json("GET", path: "/api/friends", token: token)
    }

    func friendStatuses(token: String) async throws -> [UserStatusEntry] {
        try await json("GET", path: "/api/friends/statuses", token: token)
    }

    func listFriendRequests(token: String, direction: String = "incoming") async throws -> [FriendRequestView] {
        try await json("GET", path: "/api/friend-requests", token: token, query: [("direction", direction)])
    }

    func sendFriendRequest(token: String, userId: String) async throws {
        struct Payload: Encodable { let user_id: String }
        try await send("POST", path: "/api/friend-requests", token: token, body: Payload(user_id: userId))
    }

    func respondFriendRequest(token: String, userId: String, accept: Bool) async throws {
        struct Payload: Encodable { let action: String }
        try await send(
            "PATCH",
            path: "/api/friend-requests/\(userId)",
            token: token,
            body: Payload(action: accept ? "accept" : "decline")
        )
    }

    func cancelFriendRequest(token: String, userId: String) async throws {
        try await send("DELETE", path: "/api/friend-requests/\(userId)", token: token)
    }

    func removeFriend(token: String, userId: String) async throws {
        try await send("DELETE", path: "/api/friends/\(userId)", token: token)
    }

    func setFriendRemark(token: String, userId: String, remark: String) async throws {
        struct Payload: Encodable { let remark: String }
        try await send("PUT", path: "/api/friends/\(userId)/remark", token: token, body: Payload(remark: remark))
    }

    func listBlocks(token: String) async throws -> [SocialUser] {
        try await json("GET", path: "/api/blocks", token: token)
    }

    func blockUser(token: String, userId: String) async throws {
        try await send("PUT", path: "/api/blocks/\(userId)", token: token)
    }

    func unblockUser(token: String, userId: String) async throws {
        try await send("DELETE", path: "/api/blocks/\(userId)", token: token)
    }

    func lookupUserByUsername(token: String, username: String) async throws -> SocialUser {
        let cleaned = username.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "@", with: "")
        let encoded = cleaned.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cleaned
        return try await json("GET", path: "/api/users/by-username/\(encoded)", token: token)
    }

    func searchUsers(token: String, query: String) async throws -> [SocialUser] {
        try await json("GET", path: "/api/users/search", token: token, query: [("q", query), ("limit", "20")])
    }

    // MARK: - Sessions & Privacy

    func listDeviceSessions(token: String) async throws -> [DeviceSession] {
        try await json("GET", path: "/api/users/me/sessions", token: token)
    }

    func revokeDeviceSession(token: String, sessionId: String) async throws {
        try await send("DELETE", path: "/api/users/me/sessions/\(sessionId)", token: token)
    }

    func revokeOtherDeviceSessions(token: String) async throws {
        try await send("DELETE", path: "/api/users/me/sessions/others", token: token)
    }

    func getPrivacySettings(token: String) async throws -> PrivacySettingsResponse {
        try await json("GET", path: "/api/users/me/privacy", token: token)
    }

    func updatePrivacyRule(token: String, key: String, tier: String, allowIds: [String] = [], denyIds: [String] = []) async throws -> PrivacyRule {
        struct Payload: Encodable {
            let tier: String
            let allow_user_ids: [String]
            let deny_user_ids: [String]
        }
        return try await json(
            "PUT",
            path: "/api/users/me/privacy/\(key)",
            token: token,
            body: Payload(tier: tier, allow_user_ids: allowIds, deny_user_ids: denyIds)
        )
    }

    func openDirectChat(token: String, userId: String) async throws -> String {
        struct Payload: Encodable { let user_id: String }
        struct Response: Decodable { let room_id: String }
        let res: Response = try await json("POST", path: "/api/direct-chats", token: token, body: Payload(user_id: userId))
        return res.room_id
    }

    func listFavorites(token: String) async throws -> [FavoriteItem] {
        try await json("GET", path: "/api/favorites", token: token)
    }

    func addFavoriteNote(token: String, content: String) async throws -> FavoriteItem {
        struct Payload: Encodable { let title: String; let content: String }
        return try await json("POST", path: "/api/favorites", token: token, body: Payload(title: "", content: content))
    }

    func saveMessageToFavorites(token: String, messageId: String) async throws {
        struct Payload: Encodable { let message_ids: [String] }
        try await send("POST", path: "/api/favorites/messages", token: token, body: Payload(message_ids: [messageId]))
    }

    func removeFavorite(token: String, favoriteId: String) async throws {
        try await send("DELETE", path: "/api/favorites/\(favoriteId)", token: token)
    }

    // MARK: - APNs Push Notifications

    func pushConfig() async throws -> PushConfigResponse {
        try await json("GET", path: "/api/push/config")
    }

    func registerAPNsToken(token: String, deviceToken: String, detailLevel: String) async throws {
        struct Payload: Encodable {
            let transport: String
            let token: String
            let platform: String
            let detail_level: String
        }
        try await send(
            "POST",
            path: "/api/push/native/subscriptions",
            token: token,
            body: Payload(transport: "apns", token: deviceToken, platform: "ios", detail_level: detailLevel)
        )
    }

    func updateAPNsDetailLevel(token: String, deviceToken: String, detailLevel: String) async throws {
        struct Payload: Encodable {
            let transport: String
            let token: String
            let detail_level: String
        }
        try await send(
            "PATCH",
            path: "/api/push/native/subscriptions",
            token: token,
            body: Payload(transport: "apns", token: deviceToken, detail_level: detailLevel)
        )
    }

    func unregisterAPNsToken(token: String, deviceToken: String) async {
        struct Payload: Encodable { let transport: String; let token: String }
        _ = try? await send(
            "DELETE",
            path: "/api/push/native/subscriptions",
            token: token,
            body: Payload(transport: "apns", token: deviceToken)
        )
    }

    func sendTestPush(token: String, deviceToken: String?) async throws -> PushTestResponse {
        struct Payload: Encodable { let endpoint: String? }
        let endpoint = deviceToken.map { "apns:\($0)" }
        return try await json("POST", path: "/api/push/test", token: token, body: Payload(endpoint: endpoint))
    }
}
