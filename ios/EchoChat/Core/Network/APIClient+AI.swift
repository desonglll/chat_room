import Foundation

extension APIClient {
    func getChatAnalysis(roomId: String, token: String) async throws -> ChatAnalysisSnapshot? {
        try await json("GET", path: "/api/chats/\(roomId)/ai/analysis", token: token)
    }

    func refreshChatAnalysis(roomId: String, token: String) async throws -> ChatAnalysisSnapshot {
        try await json("POST", path: "/api/chats/\(roomId)/ai/analysis/refresh", token: token)
    }

    func askChatAI(roomId: String, question: String, token: String) async throws -> HybridAskResponse {
        struct Body: Encodable { let question: String }
        return try await json("POST", path: "/api/chats/\(roomId)/ai/ask", token: token, body: Body(question: question))
    }

    func listChatInsights(roomId: String, token: String) async throws -> [ChatAIInsight] {
        try await json("GET", path: "/api/chats/\(roomId)/ai/insights", token: token)
    }

    func generateChatInsight(roomId: String, token: String) async throws -> ChatAIInsight {
        try await json("POST", path: "/api/chats/\(roomId)/ai/insights/generate", token: token)
    }

    func dismissChatInsight(roomId: String, insightId: String, token: String) async throws {
        try await send("POST", path: "/api/chats/\(roomId)/ai/insights/\(insightId)/dismiss", token: token)
    }

    func composerAssist(
        roomId: String,
        mode: String,
        draft: String = "",
        tone: String = "",
        replyToMessageId: String? = nil,
        token: String
    ) async throws -> ComposerAssistResponse {
        struct Body: Encodable {
            let mode: String
            let draft: String
            let tone: String
            let reply_to_message_id: String?
        }
        return try await json(
            "POST",
            path: "/api/chats/\(roomId)/ai/composer-assist",
            token: token,
            body: Body(mode: mode, draft: draft, tone: tone, reply_to_message_id: replyToMessageId)
        )
    }
}
