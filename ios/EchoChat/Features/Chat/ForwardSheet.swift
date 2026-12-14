import SwiftUI

struct ForwardSheet: View {
    let message: ChatMessage
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var selectedRoomIds: Set<String> = []
    @State private var searchText = ""
    @State private var isSending = false

    private var candidates: [ConversationSummary] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let active = appState.conversations.filter { !$0.locked }
        guard !q.isEmpty else { return active }
        return active.filter { $0.displayTitle.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            List(candidates) { conv in
                let selected = selectedRoomIds.contains(conv.roomId)
                Button {
                    Haptics.selection()
                    if selected {
                        selectedRoomIds.remove(conv.roomId)
                    } else {
                        selectedRoomIds.insert(conv.roomId)
                    }
                } label: {
                    HStack(spacing: 12) {
                        AvatarView(
                            title: conv.displayTitle,
                            avatarEmoji: conv.avatarEmoji,
                            seed: conv.roomId,
                            size: 40
                        )
                        Text(conv.displayTitle)
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(selected ? appState.accent.color : Color(UIColor.tertiaryLabel))
                    }
                }
            }
            .searchable(text: $searchText, prompt: "搜索目标对话")
            .navigationTitle("转发消息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("发送(\(selectedRoomIds.count))") {
                        Task { await forward() }
                    }
                    .fontWeight(.semibold)
                    .disabled(selectedRoomIds.isEmpty || isSending)
                }
            }
        }
    }

    private func forward() async {
        isSending = true
        defer { isSending = false }
        do {
            try await appState.api.forwardMessages(
                token: appState.token,
                messageIds: [message.id],
                targetChatIds: Array(selectedRoomIds)
            )
            Haptics.success()
            appState.showToast("已转发到 \(selectedRoomIds.count) 个对话")
            dismiss()
        } catch {
            Haptics.error()
            appState.showToast(error.localizedDescription)
        }
    }
}
