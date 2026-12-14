import Foundation

nonisolated struct ChatTopicItem: Codable, Sendable, Identifiable {
    var id: String { topic }
    let topic: String
    let weight: Double
    let summary: String
}

nonisolated struct ChatDecisionItem: Codable, Sendable, Identifiable {
    var id: String { title + detail }
    let title: String
    let detail: String
    let sourceMessageIds: [String]

    enum CodingKeys: String, CodingKey {
        case title, detail
        case sourceMessageIds = "source_message_ids"
    }
}

nonisolated struct ChatOpenQuestionItem: Codable, Sendable, Identifiable {
    var id: String { question }
    let question: String
    let askedBy: String
    let sourceMessageId: String?

    enum CodingKeys: String, CodingKey {
        case question
        case askedBy = "asked_by"
        case sourceMessageId = "source_message_id"
    }
}

nonisolated struct ChatActionItem: Codable, Sendable, Identifiable {
    var id: String { title + assignee }
    let title: String
    let assignee: String
    let urgency: String
    let sourceMessageId: String?

    enum CodingKeys: String, CodingKey {
        case title, assignee, urgency
        case sourceMessageId = "source_message_id"
    }
}

nonisolated struct ChatAnalysisSnapshot: Codable, Sendable {
    let roomId: String
    let summary: String
    let topics: [ChatTopicItem]
    let decisions: [ChatDecisionItem]
    let openQuestions: [ChatOpenQuestionItem]
    let actionItems: [ChatActionItem]
    let moodLabel: String
    let moodSummary: String
    let messageCountAnalyzed: Int
    let modelUsed: String
    let updatedAt: String
    let isStale: Bool
    let newMessagesSince: Int

    enum CodingKeys: String, CodingKey {
        case summary, topics, decisions
        case roomId = "room_id"
        case openQuestions = "open_questions"
        case actionItems = "action_items"
        case moodLabel = "mood_label"
        case moodSummary = "mood_summary"
        case messageCountAnalyzed = "message_count_analyzed"
        case modelUsed = "model_used"
        case updatedAt = "updated_at"
        case isStale = "is_stale"
        case newMessagesSince = "new_messages_since"
    }
}

nonisolated struct ChatAIInsight: Codable, Sendable, Identifiable, Equatable {
    let id: String
    let roomId: String
    let kind: String
    let title: String
    let body: String
    let suggestedPrompts: [String]
    let sourceMessageIds: [String]
    let confidence: Double
    let status: String
    let triggeredBy: String
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, kind, title, body, confidence, status
        case roomId = "room_id"
        case suggestedPrompts = "suggested_prompts"
        case sourceMessageIds = "source_message_ids"
        case triggeredBy = "triggered_by"
        case createdAt = "created_at"
    }
}

nonisolated struct HybridAskCitation: Codable, Sendable, Identifiable {
    var id: String { messageId }
    let label: String
    let messageId: String
    let sender: String
    let snippet: String
    let createdAt: String
    let score: Double

    enum CodingKeys: String, CodingKey {
        case label, sender, snippet, score
        case messageId = "message_id"
        case createdAt = "created_at"
    }
}

nonisolated struct HybridAskResponse: Codable, Sendable {
    let answer: String
    let citations: [HybridAskCitation]
    let retrievalMode: String
    let memoryUsed: Bool
    let modelUsed: String
    let latencyMs: Int

    enum CodingKeys: String, CodingKey {
        case answer, citations
        case retrievalMode = "retrieval_mode"
        case memoryUsed = "memory_used"
        case modelUsed = "model_used"
        case latencyMs = "latency_ms"
    }
}

nonisolated struct ComposerAssistResponse: Codable, Sendable {
    let mode: String
    let suggestions: [String]
    let rewrittenDraft: String?
    let rationale: String
    let modelUsed: String
    let latencyMs: Int

    enum CodingKeys: String, CodingKey {
        case mode, suggestions, rationale
        case rewrittenDraft = "rewritten_draft"
        case modelUsed = "model_used"
        case latencyMs = "latency_ms"
    }
}
