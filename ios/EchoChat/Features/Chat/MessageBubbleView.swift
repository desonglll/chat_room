import SwiftUI
import UIKit

struct MessageBubbleView: View {
    let message: ChatMessage
    let isOutgoing: Bool
    let isGroup: Bool
    let showSenderHeader: Bool
    let showTail: Bool
    let isReadByPeer: Bool
    let isPinned: Bool
    let isHighlighted: Bool
    let currentUserId: String
    let accentColor: Color

    let onReply: () -> Void
    let onTapReplyTarget: (String) -> Void
    let onEdit: () -> Void
    let onRecall: () -> Void
    let onForward: () -> Void
    let onSaveFavorite: () -> Void
    let onTogglePin: () -> Void
    let onReact: (String) -> Void
    let onOpenPhoto: (PhotoViewerItem) -> Void
    let onDownloadFile: (Attachment) -> Void

    @State private var swipeOffset: CGFloat = 0
    @State private var swipeTriggered = false

    private let quickReactions = ["👍", "❤️", "😂", "😮", "🔥", "🎉"]

    var body: some View {
        ZStack(alignment: .trailing) {
            // Reply indicator revealed on swipe-left
            if swipeOffset < -6 {
                Image(systemName: "arrowshape.turn.up.left.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(accentColor.opacity(min(1, abs(swipeOffset) / 48)), in: Circle())
                    .scaleEffect(swipeTriggered ? 1.12 : min(1, abs(swipeOffset) / 46))
                    .padding(.trailing, 14)
            }

            HStack(alignment: .bottom, spacing: 8) {
                if isOutgoing {
                    Spacer(minLength: 48)
                } else if isGroup {
                    if showTail {
                        AvatarView(
                            title: message.sender,
                            avatarEmoji: message.senderAvatar,
                            seed: message.senderId ?? message.sender,
                            size: 30
                        )
                    } else {
                        Color.clear.frame(width: 30, height: 1)
                    }
                }

                VStack(alignment: isOutgoing ? .trailing : .leading, spacing: 4) {
                    bubbleContent
                        .background(
                            BubbleShape(isOutgoing: isOutgoing, showTail: showTail)
                                .fill(isOutgoing ? EchoColors.outgoingBubble : EchoColors.incomingBubble)
                        )
                        .overlay(
                            BubbleShape(isOutgoing: isOutgoing, showTail: showTail)
                                .stroke(isHighlighted ? accentColor : .clear, lineWidth: isHighlighted ? 2 : 0)
                        )
                        .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
                        .contextMenu {
                            contextMenuItems
                        }

                    if !message.reactions.isEmpty && !message.isRecalled {
                        reactionsRow
                    }
                }

                if !isOutgoing {
                    Spacer(minLength: 48)
                }
            }
            .padding(.horizontal, 12)
            .offset(x: swipeOffset)
            .simultaneousGesture(
                DragGesture(minimumDistance: 20, coordinateSpace: .local)
                    .onChanged { value in
                        guard !message.isRecalled else { return }
                        let dx = value.translation.width
                        let dy = value.translation.height
                        guard dx < 0, abs(dx) > abs(dy) * 1.4 else { return }
                        let clamped = max(-72, dx * 0.72)
                        swipeOffset = clamped
                        if clamped <= -48 && !swipeTriggered {
                            swipeTriggered = true
                            Haptics.medium()
                        }
                    }
                    .onEnded { _ in
                        let shouldReply = swipeTriggered
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                            swipeOffset = 0
                        }
                        swipeTriggered = false
                        if shouldReply {
                            onReply()
                        }
                    }
            )
        }
    }

    @ViewBuilder
    private var bubbleContent: some View {
        if message.isRecalled {
            HStack(spacing: 6) {
                Image(systemName: "arrow.uturn.backward.circle")
                    .font(.footnote)
                Text("此消息已撤回")
                    .font(.subheadline.italic())
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
        } else {
            let hasPhoto = message.attachment?.isImage == true
            VStack(alignment: .trailing, spacing: 2) {
                VStack(alignment: .leading, spacing: 5) {
                    if !isOutgoing && isGroup && showSenderHeader {
                        Text(message.sender)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(EchoColors.senderColor(for: message.senderId ?? message.sender))
                            .padding(.horizontal, 12)
                            .padding(.top, 8)
                    }

                    if let fwd = message.forwardedFrom {
                        HStack(spacing: 4) {
                            Image(systemName: "arrowshape.turn.up.right.fill")
                                .font(.caption2)
                            Text("转发自 \(fwd.sender)")
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(isOutgoing ? EchoColors.outgoingMeta : accentColor)
                        .padding(.horizontal, 12)
                        .padding(.top, (!isOutgoing && isGroup && showSenderHeader) ? 0 : 8)
                    }

                    if let reply = message.replyTo {
                        replyPreviewBlock(reply)
                            .padding(.horizontal, 10)
                            .padding(.top, hasTopHeader ? 2 : 8)
                    }

                    if let voice = message.voice, let att = message.attachment {
                        VoiceBubbleContent(
                            messageId: message.id,
                            voice: voice,
                            attachment: att,
                            isOutgoing: isOutgoing,
                            accentColor: accentColor
                        )
                        .padding(.horizontal, 10)
                        .padding(.top, hasTopHeader ? 2 : 8)
                    } else if let att = message.attachment {
                        if att.isImage {
                            photoAttachmentView(att)
                                .padding(.top, hasTopHeader ? 4 : 3)
                                .padding(.horizontal, 3)
                        } else {
                            fileAttachmentView(att)
                                .padding(.horizontal, 10)
                                .padding(.top, hasTopHeader ? 2 : 8)
                        }
                    }

                    if !message.content.isEmpty {
                        Text(message.content)
                            .font(.system(size: 16))
                            .foregroundStyle(isOutgoing ? EchoColors.outgoingText : Color.primary)
                            .textSelection(.enabled)
                            .padding(.horizontal, 12)
                            .padding(.top, (hasTopHeader || message.attachment != nil) ? 2 : 8)
                    }

                    if let preview = message.linkPreview, !preview.title.isEmpty {
                        linkPreviewCard(preview)
                            .padding(.horizontal, 10)
                    }
                }
                .frame(maxWidth: hasPhoto ? 258 : 284, alignment: .leading)

                metaRow
                    .padding(.horizontal, 11)
                    .padding(.bottom, 6)
            }
            .frame(minWidth: 72, alignment: .trailing)
        }
    }

    private var hasTopHeader: Bool {
        (!isOutgoing && isGroup && showSenderHeader) || message.forwardedFrom != nil || message.replyTo != nil
    }

    private func replyPreviewBlock(_ reply: ReplyPreview) -> some View {
        Button {
            Haptics.selection()
            onTapReplyTarget(reply.messageId)
        } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(isOutgoing ? EchoColors.outgoingMeta : accentColor)
                    .frame(width: 3)

                VStack(alignment: .leading, spacing: 2) {
                    Text(reply.sender)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isOutgoing ? EchoColors.outgoingMeta : accentColor)
                        .lineLimit(1)

                    Text(reply.recalled ? "原消息已撤回" : (reply.content.isEmpty ? (reply.attachmentFileName ?? "[媒体]") : reply.content))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: 230, alignment: .leading)
            .background((isOutgoing ? Color.black.opacity(0.06) : accentColor.opacity(0.08)), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func photoAttachmentView(_ att: Attachment) -> some View {
        Button {
            guard let original = att.originalAbsoluteURL else { return }
            Haptics.light()
            onOpenPhoto(PhotoViewerItem(
                id: att.id,
                title: message.sender,
                subtitle: DateFormatting.chatListTime(message.createdAt),
                previewURL: att.previewAbsoluteURL,
                originalURL: original,
                fileName: att.fileName
            ))
        } label: {
            CachedAsyncImage(url: att.previewAbsoluteURL, fallbackURL: att.originalAbsoluteURL) { image in
                image
                    .resizable()
                    .scaledToFill()
                    .frame(minWidth: 160, maxWidth: 252, minHeight: 130, maxHeight: 280)
                    .clipped()
            } placeholder: {
                ZStack {
                    Color(UIColor.secondarySystemFill)
                    ProgressView()
                }
                .frame(width: 220, height: 170)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func fileAttachmentView(_ att: Attachment) -> some View {
        Button {
            Haptics.light()
            onDownloadFile(att)
        } label: {
            HStack(spacing: 11) {
                Circle()
                    .fill(accentColor.opacity(0.16))
                    .frame(width: 42, height: 42)
                    .overlay {
                        Image(systemName: att.isVideo ? "play.fill" : "doc.fill")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(accentColor)
                    }

                VStack(alignment: .leading, spacing: 3) {
                    Text(att.fileName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isOutgoing ? EchoColors.outgoingText : Color.primary)
                        .lineLimit(1)
                    Text(DateFormatting.formatBytes(att.sizeBytes))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 6)

                Image(systemName: "arrow.down.circle")
                    .font(.title3)
                    .foregroundStyle(accentColor)
            }
            .padding(8)
            .frame(minWidth: 210, maxWidth: 256)
            .background(Color.black.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func linkPreviewCard(_ preview: LinkPreview) -> some View {
        Link(destination: URL(string: preview.url) ?? URL(string: "https://chat.sd-machine.online")!) {
            VStack(alignment: .leading, spacing: 3) {
                if !preview.siteName.isEmpty {
                    Text(preview.siteName)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accentColor)
                }
                Text(preview.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                if !preview.description.isEmpty {
                    Text(preview.description)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .padding(8)
            .frame(maxWidth: 245, alignment: .leading)
            .background(Color.black.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private var metaRow: some View {
        HStack(spacing: 4) {
            if message.isEdited {
                Text("已编辑")
                    .font(.system(size: 10.5))
                    .foregroundStyle(isOutgoing ? EchoColors.outgoingMeta : EchoColors.incomingMeta)
            }
            Text(DateFormatting.messageTime(message.createdAt))
                .font(.system(size: 10.5))
                .monospacedDigit()
                .foregroundStyle(isOutgoing ? EchoColors.outgoingMeta : EchoColors.incomingMeta)

            if isOutgoing {
                deliveryIcon
            }
        }
    }

    @ViewBuilder
    private var deliveryIcon: some View {
        switch message.deliveryState {
        case .sending:
            Image(systemName: "clock")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(EchoColors.outgoingMeta)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.red)
        case .sent, .read:
            HStack(spacing: -5) {
                Image(systemName: "checkmark")
                if isReadByPeer {
                    Image(systemName: "checkmark")
                }
            }
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(isReadByPeer ? accentColor : EchoColors.outgoingMeta)
        }
    }

    private var reactionsRow: some View {
        HStack(spacing: 5) {
            ForEach(message.reactions, id: \.emoji) { reaction in
                let isMine = reaction.userIds.contains(currentUserId)
                Button {
                    onReact(reaction.emoji)
                } label: {
                    HStack(spacing: 4) {
                        Text(reaction.emoji)
                            .font(.caption)
                        if reaction.userIds.count > 1 {
                            Text("\(reaction.userIds.count)")
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .foregroundStyle(isMine ? .white : .primary)
                    .background(isMine ? accentColor : Color(UIColor.secondarySystemBackground), in: Capsule())
                    .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var contextMenuItems: some View {
        if !message.isRecalled {
            Menu("回应表情") {
                ForEach(quickReactions, id: \.self) { emoji in
                    Button(emoji) { onReact(emoji) }
                }
            }

            Button { onReply() } label: {
                Label("回复", systemImage: "arrowshape.turn.up.left")
            }

            if !message.content.isEmpty {
                Button {
                    UIPasteboard.general.string = message.content
                    Haptics.light()
                } label: {
                    Label("复制文字", systemImage: "doc.on.doc")
                }
            }

            Button { onForward() } label: {
                Label("转发", systemImage: "arrowshape.turn.up.right")
            }

            Button { onSaveFavorite() } label: {
                Label("收藏消息", systemImage: "bookmark")
            }

            Button { onTogglePin() } label: {
                Label(isPinned ? "取消置顶" : "置顶消息", systemImage: isPinned ? "pin.slash" : "pin")
            }

            if isOutgoing && !message.content.isEmpty && message.attachment == nil {
                Button { onEdit() } label: {
                    Label("编辑消息", systemImage: "pencil")
                }
            }

            if isOutgoing {
                Divider()
                Button(role: .destructive) { onRecall() } label: {
                    Label("撤回消息", systemImage: "arrow.uturn.backward")
                }
            }
        }
    }
}

private struct VoiceBubbleContent: View {
    let messageId: String
    let voice: VoiceNote
    let attachment: Attachment
    let isOutgoing: Bool
    let accentColor: Color

    private let voiceManager = VoiceManager.shared

    private var isThisPlaying: Bool {
        voiceManager.playingMessageId == messageId && voiceManager.isPlaying
    }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                guard let url = attachment.originalAbsoluteURL else { return }
                Haptics.light()
                Task { await voiceManager.togglePlay(messageId: messageId, url: url) }
            } label: {
                Circle()
                    .fill(accentColor)
                    .frame(width: 40, height: 40)
                    .overlay {
                        Image(systemName: isThisPlaying ? "pause.fill" : "play.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .offset(x: isThisPlaying ? 0 : 1)
                    }
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: 2) {
                    let bars = sampledBars
                    ForEach(Array(bars.enumerated()), id: \.offset) { idx, level in
                        let ratio = Double(idx) / Double(max(1, bars.count))
                        let filled = isThisPlaying && ratio <= voiceManager.playbackProgress
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(filled ? accentColor : Color.secondary.opacity(0.45))
                            .frame(width: 2.5, height: max(4, CGFloat(level) / 31.0 * 22.0))
                    }
                }
                .frame(height: 22)

                HStack(spacing: 6) {
                    Text(DateFormatting.formatDuration(ms: voice.durationMs))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if !isOutgoing && !voice.listened {
                        Circle()
                            .fill(accentColor)
                            .frame(width: 6, height: 6)
                    }
                }
            }
        }
        .frame(minWidth: 190)
    }

    private var sampledBars: [Int] {
        let src = voice.waveform
        guard !src.isEmpty else { return Array(repeating: 10, count: 28) }
        let target = 28
        return (0..<target).map { i in
            let idx = min(src.count - 1, (i * src.count) / target)
            return src[idx]
        }
    }
}
