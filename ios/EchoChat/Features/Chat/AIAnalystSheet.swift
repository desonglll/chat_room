import SwiftUI

struct AIAnalystSheet: View {
    @Bindable var viewModel: ChatViewModel
    let accentColor: Color
    let onJumpToMessage: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab = 0
    @State private var analysis: ChatAnalysisSnapshot?
    @State private var loadingAnalysis = false
    @State private var question = ""
    @State private var asking = false
    @State private var qaHistory: [(String, HybridAskResponse)] = []
    @State private var generatingInsight = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("模块", selection: $selectedTab) {
                    Text("全局记忆").tag(0)
                    Text("RAG 问答").tag(1)
                    Text("主动话题 (\(viewModel.activeInsights.count))").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 6)
                }

                TabView(selection: $selectedTab) {
                    analysisTab.tag(0)
                    askTab.tag(1)
                    insightsTab.tag(2)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
            .navigationTitle("AI 会话分析师")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                await loadInitial()
            }
        }
    }

    private var analysisTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    if let analysis {
                        Text("已分析 \(analysis.messageCountAnalyzed) 条 · \(analysis.isStale ? "新增 \(analysis.newMessagesSince) 条" : "最新")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("点击开始分析完整会话记忆")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task { await refreshAnalysis() }
                    } label: {
                        HStack(spacing: 5) {
                            if loadingAnalysis { ProgressView().controlSize(.mini) }
                            Text(analysis == nil ? "深度分析" : "增量刷新")
                        }
                        .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accentColor)
                    .disabled(loadingAnalysis)
                }

                if let analysis {
                    card(title: "核心摘要 · \(analysis.moodLabel)") {
                        Text(analysis.summary)
                            .font(.subheadline)
                        if !analysis.moodSummary.isEmpty {
                            Text("氛围：\(analysis.moodSummary)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if !analysis.topics.isEmpty {
                        card(title: "活跃主题") {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(analysis.topics) { item in
                                        Button {
                                            fillDraft("关于「\(item.topic)」，我们进一步同步下：")
                                        } label: {
                                            Text("#\(item.topic)")
                                                .font(.caption.weight(.medium))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(accentColor.opacity(0.12), in: Capsule())
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if !analysis.decisions.isEmpty {
                        card(title: "已达成决策") {
                            ForEach(analysis.decisions) { d in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("• \(d.title)").font(.subheadline.weight(.medium))
                                    if !d.detail.isEmpty {
                                        Text(d.detail).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }

                    if !analysis.openQuestions.isEmpty {
                        card(title: "未决问题（轻点填入回复）") {
                            ForEach(analysis.openQuestions) { q in
                                Button {
                                    fillDraft("回复关于「\(q.question)」：")
                                } label: {
                                    Text("❓ \(q.question)")
                                        .font(.subheadline)
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }

                    if !analysis.actionItems.isEmpty {
                        card(title: "待办行动项") {
                            ForEach(analysis.actionItems) { a in
                                Text("[\(a.urgency)] \(a.title) · \(a.assignee)")
                                    .font(.subheadline)
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    private var askTab: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                TextField("针对本会话任意历史提问…", text: $question)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.send)
                    .onSubmit { Task { await submitQuestion() } }
                Button {
                    Task { await submitQuestion() }
                } label: {
                    if asking { ProgressView().controlSize(.mini) } else { Text("提问") }
                }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
                .disabled(asking || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(qaHistory.enumerated()), id: \.offset) { _, pair in
                        card(title: "Q: \(pair.0) · \(pair.1.latencyMs)ms") {
                            Text(pair.1.answer)
                                .font(.subheadline)
                            if !pair.1.citations.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(pair.1.citations) { cite in
                                            Button {
                                                dismiss()
                                                onJumpToMessage(cite.messageId)
                                            } label: {
                                                Text("[\(cite.label)] \(cite.sender)")
                                                    .font(.caption.weight(.medium))
                                                    .padding(.horizontal, 9)
                                                    .padding(.vertical, 5)
                                                    .background(accentColor.opacity(0.14), in: Capsule())
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var insightsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    Task { await triggerInsight() }
                } label: {
                    HStack {
                        if generatingInsight { ProgressView().controlSize(.mini) }
                        Text(generatingInsight ? "正在洞察对话脉络…" : "立即生成话题与洞察")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
                .disabled(generatingInsight)

                ForEach(viewModel.activeInsights) { ins in
                    card(title: ins.title) {
                        Text(ins.body).font(.subheadline)
                        ForEach(ins.suggestedPrompts, id: \.self) { prompt in
                            Button {
                                fillDraft(prompt)
                            } label: {
                                Text("💬 \(prompt)")
                                    .font(.caption)
                                    .multilineTextAlignment(.leading)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                            }
                        }
                        Button("忽略此推送", role: .destructive) {
                            Task { await viewModel.dismissInsight(ins.id) }
                        }
                        .font(.caption)
                    }
                }
            }
            .padding(16)
        }
    }

    private func card<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private func fillDraft(_ text: String) {
        viewModel.draftText = text
        Haptics.light()
        dismiss()
    }

    private func loadInitial() async {
        let token = AppState.shared.token
        guard !token.isEmpty else { return }
        if let snap = try? await AppState.shared.api.getChatAnalysis(roomId: viewModel.roomId, token: token) {
            analysis = snap
        }
        await viewModel.loadActiveInsights()
    }

    private func refreshAnalysis() async {
        let token = AppState.shared.token
        guard !token.isEmpty else { return }
        loadingAnalysis = true
        errorMessage = nil
        defer { loadingAnalysis = false }
        do {
            analysis = try await AppState.shared.api.refreshChatAnalysis(roomId: viewModel.roomId, token: token)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func submitQuestion() async {
        let token = AppState.shared.token
        guard !token.isEmpty else { return }
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        asking = true
        errorMessage = nil
        defer { asking = false }
        do {
            let res = try await AppState.shared.api.askChatAI(roomId: viewModel.roomId, question: q, token: token)
            qaHistory.insert((q, res), at: 0)
            question = ""
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func triggerInsight() async {
        let token = AppState.shared.token
        guard !token.isEmpty else { return }
        generatingInsight = true
        errorMessage = nil
        defer { generatingInsight = false }
        do {
            let created = try await AppState.shared.api.generateChatInsight(roomId: viewModel.roomId, token: token)
            viewModel.pushInsight(created)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
