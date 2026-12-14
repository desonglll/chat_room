import SwiftUI

struct ReadReceiptsSheet: View {
    let viewModel: ChatViewModel
    let message: ChatMessage
    let accentColor: Color

    @Environment(\.dismiss) private var dismiss
    @State private var details: MessageReadDetails?
    @State private var isLoading = true
    @State private var errorMessage: String?

    private var liveMergedDetails: MessageReadDetails? {
        guard let base = details else { return nil }
        guard let targetIdx = viewModel.messages.firstIndex(where: { $0.id == message.id }) else { return base }
        var readBy = base.readBy
        var unreadBy: [MessageReaderEntry] = []
        for entry in base.unreadBy {
            if let cursorMsgId = viewModel.readReceipts[entry.userId],
               let readIdx = viewModel.messages.firstIndex(where: { $0.id == cursorMsgId }),
               readIdx >= targetIdx {
                readBy.insert(
                    MessageReaderEntry(
                        userId: entry.userId,
                        username: entry.username,
                        displayName: entry.displayName,
                        avatarEmoji: entry.avatarEmoji,
                        readAt: viewModel.readTimestamps[entry.userId] ?? ISO8601DateFormatter().string(from: Date())
                    ),
                    at: 0
                )
            } else {
                unreadBy.append(entry)
            }
        }
        return MessageReadDetails(
            messageId: base.messageId,
            totalRecipients: readBy.count + unreadBy.count,
            readCount: readBy.count,
            readBy: readBy,
            unreadBy: unreadBy
        )
    }

    var body: some View {
        NavigationStack {
            Group {
                if isLoading && liveMergedDetails == nil {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在加载已读详情…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage {
                    ContentUnavailableView(
                        "加载失败",
                        systemImage: "exclamationmark.triangle",
                        description: Text(errorMessage)
                    )
                } else if let data = liveMergedDetails {
                    List {
                        Section {
                            HStack(spacing: 10) {
                                Label("已读 \(data.readCount)", systemImage: "checkmark.circle.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(accentColor)
                                Spacer()
                                Label("未读 \(data.unreadBy.count)", systemImage: "circle.dotted")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }

                        Section("已读（\(data.readBy.count)）") {
                            if data.readBy.isEmpty {
                                Text("暂无人已读")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(data.readBy) { entry in
                                    readerRow(entry, showReadTime: true)
                                }
                            }
                        }

                        Section("未读（\(data.unreadBy.count)）") {
                            if data.unreadBy.isEmpty {
                                Text("所有成员均已读")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(data.unreadBy) { entry in
                                    readerRow(entry, showReadTime: false)
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("消息已读详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task(id: message.id) {
            isLoading = true
            errorMessage = nil
            do {
                details = try await viewModel.fetchReadReceipts(for: message.id)
            } catch {
                errorMessage = "无法获取已读详情，请稍后再试"
            }
            isLoading = false
        }
    }

    private func readerRow(_ entry: MessageReaderEntry, showReadTime: Bool) -> some View {
        HStack(spacing: 12) {
            AvatarView(
                title: entry.shownName,
                avatarEmoji: entry.avatarEmoji,
                seed: entry.userId,
                size: 36
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.shownName)
                    .font(.subheadline.weight(.medium))
                if entry.shownName != entry.username {
                    Text("@\(entry.username)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if showReadTime, let readAt = entry.readAt {
                Text(DateFormatting.chatListTime(readAt))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
