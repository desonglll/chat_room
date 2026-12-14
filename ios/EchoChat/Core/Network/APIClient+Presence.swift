import Foundation

extension APIClient {
    func getRoomPresence(token: String, chatId: String) async throws -> RoomPresenceSnapshot {
        try await json("GET", path: "/api/chats/\(chatId)/presence", token: token)
    }
}
