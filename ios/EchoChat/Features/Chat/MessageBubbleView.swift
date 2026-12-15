import SwiftUI
import UIKit

struct MessageBubbleView: View, Equatable {
    let row: ChatTimelineRow
    let isGroup: Bool
    let currentUserId: String
    let accentColor: Color

    let onReply: () -> Void
    let onTapReplyTarget: (String) -> Void
    let onEdit: () -> Void
    let onRecall: () -> Void
    let onForward: () -> Void
    let onSaveFavorite: () -> Void
    let onTogglePin: () -> Void
    let onViewReadReceipts: (() -> Void)?
    let onReact: (String) -> Void
    let onTapFailed: () -> Void
    let onPlayVoice: () -> Void
    let onOpenPhoto: (PhotoViewerItem) -> Void
    let onDownloadFile: (Attachment) -> Void

    static func == (lhs: MessageBubbleView, rhs: MessageBubbleView) -> Bool {
        lhs.row == rhs.row
            && lhs.isGroup == rhs.isGroup
            && lhs.currentUserId == rhs.currentUserId
            && lhs.accentColor == rhs.accentColor
    }

    private var message: ChatMessage { row.message }
    private var isOutgoing: Bool { row.isOutgoing }
    private var showSenderHeader: Bool { row.showSenderHeader }
    private var showTail: Bool { row.showTail }
    private var readSummary: MessageReadSummary? { row.readSummary }
    private var isPinned: Bool { row.isPinned }
    private var isHighlighted: Bool { row.isHighlighted }
    private var timeText: String { row.timeText }

    @State private var swipeOffset: CGFloat = 0
    @State private var swipeTriggered = false
    @State private var showDoubleTapHeart = false
    @State private var revealedSensitive = false

    private let quickReactions = ["👍", "❤️", "😂", "😮", "🔥", "🎉"]

    private var isCaptionlessPhoto: Bool {
        !message.isRecalled
            && message.attachment?.isImage == true
            && message.content.isEmpty
            && (message.linkPreview == nil || message.linkPreview?.title.isEmpty == true)
    }

    private var usesInlineMeta: Bool {
        !isCaptionlessPhoto
            && !message.content.isEmpty
            && (message.linkPreview == nil || message.linkPreview?.title.isEmpty == true)
    }

    private var isReadByPeer: Bool {
        (readSummary?.readCount ?? 0) > 0
    }

    private var groupReadBadge: String? {
        guard isOutgoing, isGroup, let summary = readSummary, summary.totalRecipients > 1 else { return nil }
        return "\(summary.readCount)/\(summary.totalRecipients)"
    }

    private var inlineMetaAttributedText: AttributedString {
        var result = RichMessageText.attributed(message.content, accentColor: accentColor)
        var spacerText = " \u{00A0}"
        if isPinned { spacerText += "★\u{00A0}" }
        if message.editedAt != nil { spacerText += "已编辑\u{00A0}" }
        spacerText += timeText
        if let badge = groupReadBadge { spacerText += "\u{00A0}\(badge)" }
        if isOutgoing { spacerText += "\u{00A0}✓✓" }
        var suffix = AttributedString(spacerText)
        suffix.font = .system(size: 11)
        suffix.foregroundColor = .clear
        result.append(suffix)
        return result
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            if swipeOffset < -6 {
                Image(systemName: "arrowshape.turn.up.left.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(accentColor.opacity(min(1, abs(swipeOffset) / 48)), in: Circle())
                    .scaleEffect(swipeTriggered ? 1.14 : min(1, abs(swipeOffset) / 46))
                    .padding(.trailing, 14)
            }

            HStack(alignment: .bottom, spacing: 8) {
                if isOutgoing {
                    Spacer(minLength: 44)
                    if message.deliveryState == .failed {
                        Button {
                            Haptics.warning()
                            onTapFailed()
                        } label: {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(TactilePressButtonStyle(scale: 0.9))
                        .padding(.bottom, 4)
                        .accessibilityLabel("消息发送失败，点击重试")
                    }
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
                    ZStack {
                        bubbleContent
                            .background(
                                BubbleShape(isOutgoing: isOutgoing, showTail: showTail)
                                    .fill(isOutgoing ? EchoColors.outgoingBubble : EchoColors.incomingBubble)
                            )
                            .overlay(
                                BubbleShape(isOutgoing: isOutgoing, showTail: showTail)
                                    .stroke(
                                        isHighlighted ? accentColor : Color.primary.opacity(0.055),
                                        lineWidth: isHighlighted ? 2 : 0.5
                                    )
                            )
                            .contextMenu {
                                contextMenuItems
                            }
                            .onTapGesture(count: 2) {
                                guard !message.isRecalled else { return }
                                triggerQuickHeart()
                            }

                        if showDoubleTapHeart {
                            Image(systemName: "heart.fill")
                                .font(.system(size: 32, weight: .bold))
                                .foregroundStyle(.pink)
                                .transition(.scale(scale: 0.5).combined(with: .opacity))
                                .allowsHitTesting(false)
                        }
                    }

                    if !message.reactions.isEmpty && !message.isRecalled {
                        reactionsRow
                    }
                }

                if !isOutgoing {
                    Spacer(minLength: 44)
                }
            }
            .padding(.horizontal, 12)
            .offset(x: swipeOffset)
            .background {
                if !message.isRecalled {
                    HorizontalLeftSwipeInstaller(
                        onChanged: { dx in
                            let clamped = max(-72, dx * 0.72)
                            swipeOffset = clamped
                            if clamped <= -48 && !swipeTriggered {
                                swipeTriggered = true
                                Haptics.rigid()
                            }
                        },
                        onEnded: {
                            let shouldReply = swipeTriggered
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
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
        }
    }

    private func triggerQuickHeart() {
        onReact("❤️")
        Haptics.soft()
        withAnimation(.spring(response: 0.26, dampingFraction: 0.65)) {
            showDoubleTapHeart = true
        }
        Task {
            try? await Task.sleep(for: .milliseconds(520))
            withAnimation(.easeOut(duration: 0.22)) {
                showDoubleTapHeart = false
            }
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
            ConstrainedWidthLayout(maxWidth: hasPhoto ? 260 : 284) {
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
                                accentColor: accentColor,
                                onPlayStarted: onPlayVoice
                            )
                            .padding(.horizontal, 10)
                            .padding(.top, hasTopHeader ? 2 : 8)
                        } else if let att = message.attachment {
                            if att.isImage {
                                photoAttachmentView(att)
                                    .padding(.top, hasTopHeader ? 4 : 3)
                                    .padding(.horizontal, 3)
                                    .padding(.bottom, isCaptionlessPhoto ? 3 : 0)
                            } else {
                                fileAttachmentView(att)
                                    .padding(.horizontal, 10)
                                    .padding(.top, hasTopHeader ? 2 : 8)
                            }
                        }

                        if !message.content.isEmpty {
                            Text(usesInlineMeta ? inlineMetaAttributedText : RichMessageText.attributed(message.content, accentColor: accentColor))
                                .font(.system(size: 16))
                                .foregroundStyle(isOutgoing ? EchoColors.outgoingText : Color.primary)
                                .tint(isOutgoing ? EchoColors.outgoingMeta : accentColor)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityLabel(message.content)
                                .padding(.horizontal, 12)
                                .padding(.top, (hasTopHeader || message.attachment != nil) ? 2 : 7)
                                .padding(.bottom, usesInlineMeta ? 7 : 0)
                        }

                        if let preview = message.linkPreview, !preview.title.isEmpty {
                            linkPreviewCard(preview)
                                .padding(.horizontal, 10)
                        }
                    }

                    if !isCaptionlessPhoto && !usesInlineMeta {
                        metaRow(onMediaOverlay: false)
                            .padding(.horizontal, 11)
                            .padding(.bottom, 5)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if usesInlineMeta {
                        metaRow(onMediaOverlay: false)
                            .padding(.trailing, 10)
                            .padding(.bottom, 6)
                    }
                }
            }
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
            .frame(maxWidth: 234, alignment: .leading)
            .background((isOutgoing ? Color.black.opacity(0.06) : accentColor.opacity(0.08)), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func photoAttachmentView(_ att: Attachment) -> some View {
        let shouldBlur = att.isSensitive && !revealedSensitive
        return Button {
            if shouldBlur {
                Haptics.light()
                withAnimation(.easeOut(duration: 0.25)) {
                    revealedSensitive = true
                }
                return
            }
            guard let original = att.originalAbsoluteURL else { return }
            Haptics.light()
            onOpenPhoto(PhotoViewerItem(
                id: att.id,
                title: message.sender,
                subtitle: DateFormatting.chatListTime(message.createdAt),
                caption: message.content,
                previewURL: att.previewAbsoluteURL,
                originalURL: original,
                fileName: att.fileName
            ))
        } label: {
            ZStack(alignment: .bottomTrailing) {
                CachedAsyncImage(
                    url: att.previewAbsoluteURL,
                    fallbackURL: att.originalAbsoluteURL,
                    maxPixelSize: 720
                ) { image in
                    image
                        .resizable()
                        .scaledToFill()
                        .frame(width: 240, height: 180)
                        .clipped()
                } placeholder: {
                    ZStack {
                        Color(UIColor.secondarySystemFill)
                        Image(systemName: "photo")
                            .font(.title3)
                            .foregroundStyle(.tertiary)
                    }
                    .frame(width: 240, height: 180)
                }
                .blur(radius: shouldBlur ? 22 : 0)

                if shouldBlur {
                    VStack(spacing: 6) {
                        Image(systemName: "eye.slash.fill")
                            .font(.title3)
                        Text("敏感图片 · 点击查看")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.55), in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if isCaptionlessPhoto {
                    metaRow(onMediaOverlay: true)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(.black.opacity(0.48), in: Capsule())
                        .padding(7)
                }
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
                        Image(systemName: fileIconName(for: att))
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

    private func fileIconName(for att: Attachment) -> String {
        if att.isVideo { return "play.fill" }
        let ext = (att.fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "pdf": return "doc.richtext.fill"
        case "zip", "rar", "7z", "tar", "gz": return "doc.zipper"
        case "apk": return "shippingbox.fill"
        default: return "doc.fill"
        }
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

    private func metaRow(onMediaOverlay: Bool) -> some View {
        let fg: Color = if onMediaOverlay {
            .white.opacity(0.92)
        } else {
            isOutgoing ? EchoColors.outgoingMeta : EchoColors.incomingMeta
        }
        return HStack(spacing: 4) {
            if message.isEdited {
                Text("已编辑")
                    .font(.system(size: 10.5))
                    .foregroundStyle(fg)
            }
            Text(timeText)
                .font(.system(size: 10.5))
                .monospacedDigit()
                .foregroundStyle(fg)

            if isOutgoing {
                deliveryIcon(onMediaOverlay: onMediaOverlay)
            }
        }
    }

    @ViewBuilder
    private func deliveryIcon(onMediaOverlay: Bool) -> some View {
        let normalColor: Color = onMediaOverlay ? .white : EchoColors.outgoingMeta
        let readColor: Color = onMediaOverlay ? .cyan : accentColor
        switch message.deliveryState {
        case .sending:
            Image(systemName: "clock")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(normalColor)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.red)
        case .sent, .read:
            let indicator = HStack(spacing: 3) {
                if let badge = groupReadBadge {
                    Text(badge)
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(isReadByPeer ? readColor : normalColor)
                }
                HStack(spacing: -5) {
                    Image(systemName: "checkmark")
                    if isReadByPeer {
                        Image(systemName: "checkmark")
                    }
                }
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(isReadByPeer ? readColor : normalColor)
            }
            if let onViewReadReceipts {
                Button {
                    Haptics.selection()
                    onViewReadReceipts()
                } label: {
                    indicator
                }
                .buttonStyle(.plain)
                .accessibilityLabel("查看已读详情")
            } else {
                indicator
            }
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
                    .overlay(Capsule().stroke(Color.primary.opacity(isMine ? 0 : 0.08), lineWidth: 0.5))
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

            if let onViewReadReceipts, message.deliveryState != .sending && message.deliveryState != .failed {
                Button { onViewReadReceipts() } label: {
                    Label("已读详情", systemImage: "checkmark.circle")
                }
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

/// UIKit pan recognizer that rejects vertical scroll gestures BEFORE beginning
/// (`gestureRecognizerShouldBegin`), so `UIScrollView` runs on its full 120Hz hardware
/// ProMotion path with zero gesture contention during vertical scrolling.
private struct HorizontalLeftSwipeInstaller: UIViewRepresentable {
    let onChanged: (CGFloat) -> Void
    let onEnded: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onChanged: onChanged, onEnded: onEnded)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = true
        view.isMultipleTouchEnabled = false
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.delegate = context.coordinator
        pan.cancelsTouchesInView = false
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onChanged = onChanged
        context.coordinator.onEnded = onEnded
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onChanged: (CGFloat) -> Void
        var onEnded: () -> Void

        init(onChanged: @escaping (CGFloat) -> Void, onEnded: @escaping () -> Void) {
            self.onChanged = onChanged
            self.onEnded = onEnded
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: pan.view)
            return v.x < -30 && abs(v.x) > abs(v.y) * 1.6
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }

        @objc func handlePan(_ pan: UIPanGestureRecognizer) {
            switch pan.state {
            case .began, .changed:
                let dx = pan.translation(in: pan.view).x
                if dx < 0 { onChanged(dx) }
            case .ended, .cancelled, .failed:
                onEnded()
            default:
                break
            }
        }
    }
}

private enum RichMessageText {
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue | NSTextCheckingResult.CheckingType.phoneNumber.rawValue)
    private static let mentionRegex = try? NSRegularExpression(pattern: "(?<![\\w@])@[A-Za-z0-9_]{2,32}")
    private static var cache: [String: AttributedString] = [:]
    private static let maxCacheEntries = 600

    static func attributed(_ raw: String, accentColor: Color) -> AttributedString {
        // Fast path: 90%+ of chat messages contain no URL, email, phone number, or @mention.
        let needsMention = raw.contains("@")
        let needsDetector = raw.contains(".") || raw.contains("://") || hasLongDigitRun(raw)
        if !needsMention && !needsDetector {
            return AttributedString(raw)
        }

        let key = "\(raw)#\(accentColor.description)"
        if let hit = cache[key] {
            return hit
        }

        var attributed = AttributedString(raw)
        let nsRange = NSRange(raw.startIndex..<raw.endIndex, in: raw)

        if needsDetector, let detector {
            for match in detector.matches(in: raw, options: [], range: nsRange) {
                guard let swiftRange = Range(match.range, in: raw),
                      let attrRange = Range(swiftRange, in: attributed) else { continue }
                if let url = match.url {
                    attributed[attrRange].link = url
                    attributed[attrRange].underlineStyle = .single
                } else if let phone = match.phoneNumber,
                          let telURL = URL(string: "tel:\(phone.filter { $0.isNumber || $0 == "+" })") {
                    attributed[attrRange].link = telURL
                    attributed[attrRange].underlineStyle = .single
                }
            }
        }

        if needsMention, let regex = mentionRegex {
            for match in regex.matches(in: raw, options: [], range: nsRange) {
                guard let swiftRange = Range(match.range, in: raw),
                      let attrRange = Range(swiftRange, in: attributed) else { continue }
                attributed[attrRange].foregroundColor = accentColor
                attributed[attrRange].font = .system(size: 16, weight: .medium)
            }
        }
        if cache.count >= maxCacheEntries {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = attributed
        return attributed
    }

    private static func hasLongDigitRun(_ s: String) -> Bool {
        var run = 0
        for scalar in s.unicodeScalars {
            if scalar.value >= 48 && scalar.value <= 57 {
                run += 1
                if run >= 7 { return true }
            } else if scalar != "-" && scalar != " " {
                run = 0
            }
        }
        return false
    }
}

private struct VoiceBubbleContent: View {
    let messageId: String
    let voice: VoiceNote
    let attachment: Attachment
    let isOutgoing: Bool
    let accentColor: Color
    let onPlayStarted: () -> Void

    private let voiceManager = VoiceManager.shared

    private var isThisPlaying: Bool {
        voiceManager.playingMessageId == messageId && voiceManager.isPlaying
    }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                guard let url = attachment.originalAbsoluteURL else { return }
                Haptics.light()
                onPlayStarted()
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
                GeometryReader { geo in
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
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onEnded { val in
                                guard isThisPlaying, geo.size.width > 0 else { return }
                                let progress = Double(val.location.x / geo.size.width)
                                voiceManager.seek(messageId: messageId, progress: progress)
                            }
                    )
                }
                .frame(width: 132, height: 22)

                HStack(spacing: 6) {
                    if isThisPlaying {
                        Text("\(DateFormatting.formatDuration(ms: Int(voiceManager.playbackCurrentTime * 1000))) / \(DateFormatting.formatDuration(ms: voice.durationMs))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(accentColor)
                    } else {
                        Text(DateFormatting.formatDuration(ms: voice.durationMs))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if !isOutgoing && !voice.listened {
                        Circle()
                            .fill(accentColor)
                            .frame(width: 6, height: 6)
                    }
                }
            }
        }
        .frame(minWidth: 196)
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

/// Constrains maximum bubble width while preserving tight shrink-wrapping for short messages.
private struct ConstrainedWidthLayout: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let clampedWidth = proposal.width.map { min($0, maxWidth) } ?? maxWidth
        return subview.sizeThatFits(ProposedViewSize(width: clampedWidth, height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        subview.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}
