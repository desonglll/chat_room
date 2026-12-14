import SwiftUI

struct ConversationRowView: View {
    let conversation: ConversationSummary
    let isOnline: Bool
    let draftText: String?
    let currentUserId: String
    let accentColor: Color

    private var hasDraft: Bool {
        guard let draftText else { return false }
        return !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isLastMessageMine: Bool {
        !currentUserId.isEmpty && conversation.lastMessage?.senderId == currentUserId
    }

    private var subtitleText: String {
        if conversation.locked {
            return "群组已锁定，仅群主可解锁"
        }
        guard let last = conversation.lastMessage else {
            return conversation.isDirect ? "开始对话" : "暂无消息"
        }
        let preview = last.previewText
        if conversation.isDirect || last.recalled {
            return preview.isEmpty ? "暂无消息" : preview
        }
        return last.sender.isEmpty ? preview : "\(last.sender): \(preview)"
    }

    var body: some View {
        HStack(spacing: 13) {
            AvatarView(
                title: conversation.displayTitle,
                avatarEmoji: conversation.avatarEmoji,
                seed: conversation.roomId,
                size: 54,
                isOnline: conversation.isDirect && isOnline
            )

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if !conversation.isDirect {
                        Image(systemName: conversation.locked ? "lock.shield.fill" : "person.2.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(conversation.locked ? Color.orange : Color.secondary)
                    }

                    Text(conversation.displayTitle)
                        .font(.system(size: 16.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if conversation.preferences.isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 3) {
                        if isLastMessageMine && !hasDraft && !conversation.locked {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(accentColor.opacity(0.85))
                        }
                        Text(DateFormatting.chatListTime(conversation.lastActivityAt))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }

                HStack(alignment: .center, spacing: 8) {
                    if hasDraft, let draftText {
                        HStack(spacing: 4) {
                            Text("[草稿]")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.red)
                            Text(draftText.trimmingCharacters(in: .whitespacesAndNewlines))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    } else {
                        Text(subtitleText)
                            .font(.subheadline)
                            .foregroundStyle(conversation.locked ? Color.orange : Color.secondary)
                            .lineLimit(2)
                    }

                    Spacer(minLength: 4)

                    if conversation.unreadCount > 0 {
                        Text(conversation.unreadCount > 99 ? "99+" : "\(conversation.unreadCount)")
                            .font(.caption2.weight(.bold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .frame(minWidth: 21, minHeight: 21)
                            .background(
                                conversation.preferences.isMuted ? Color(UIColor.systemGray3) : accentColor,
                                in: Capsule()
                            )
                    } else if conversation.preferences.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(35))
                    }
                }
            }
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}
