import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct NativeChatComposer: View {
    @Bindable var viewModel: ChatViewModel
    let accentColor: Color
    @Binding var isInputFocused: Bool
    let keyboardHeightHint: CGFloat

    @State private var isEmojiMode = false
    @State private var showAIAssist = false
    @State private var aiAssistLoading = false
    @State private var aiAssistResult: ComposerAssistResponse?
    @State private var inputHeight: CGFloat = NativeGrowingTextView.minHeight

    @State private var showPhotoPicker = false
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var pendingPhotoBatch: PendingPhotoBatch?
    @State private var showCamera = false
    @State private var showFileImporter = false

    @State private var isSlideCancelling = false
    @State private var slideOffset: CGFloat = 0
    @State private var showMicHint = false
    @State private var micHintTask: Task<Void, Never>?
    @State private var pressStartDate: Date?

    private let voiceManager = VoiceManager.shared

    private var hasText: Bool {
        !viewModel.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            if showMicHint {
                HStack {
                    Spacer()
                    Text("按住麦克风说话，左滑取消")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.78), in: Capsule())
                        .padding(.trailing, 12)
                        .padding(.bottom, 6)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if showAIAssist {
                aiComposerStrip
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let progress = viewModel.uploadProgress {
                uploadProgressBar(progress: progress, fileName: viewModel.uploadFileName ?? "文件")
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let reply = viewModel.replyTarget {
                contextBanner(
                    icon: "arrowshape.turn.up.left.fill",
                    title: "回复 \(reply.sender)",
                    subtitle: reply.content.isEmpty ? (reply.attachment?.fileName ?? "[媒体]") : reply.content
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let editing = viewModel.editingTarget {
                contextBanner(
                    icon: "pencil",
                    title: "正在编辑消息",
                    subtitle: editing.content
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            HStack(alignment: .bottom, spacing: 8) {
                if voiceManager.isRecording {
                    recordingStrip
                } else {
                    attachButton
                    inputPill
                }

                trailingActionButton
                    .animation(.spring(response: 0.22, dampingFraction: 0.88), value: hasText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .background(.bar, ignoresSafeAreaEdges: .bottom)
        .overlay(alignment: .top) {
            Divider().opacity(0.55)
        }
        .photosPicker(
            isPresented: $showPhotoPicker,
            selection: $selectedPhotoItems,
            maxSelectionCount: 9,
            matching: .images,
            photoLibrary: .shared()
        )
        .onChange(of: selectedPhotoItems) { _, items in
            guard !items.isEmpty else { return }
            selectedPhotoItems = []
            Task {
                var loaded: [UIImage] = []
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        loaded.append(image)
                    }
                }
                if !loaded.isEmpty {
                    pendingPhotoBatch = PendingPhotoBatch(images: loaded)
                }
            }
        }
        .sheet(item: $pendingPhotoBatch) { batch in
            MediaPreviewSheet(
                images: batch.images,
                defaultCompress: AppState.shared.compressPhotosByDefault,
                accentColor: accentColor
            ) { images, caption, compress in
                Task {
                    await viewModel.uploadPhotos(images, caption: caption, compress: compress)
                }
            }
        }
        .sheet(isPresented: $showCamera) {
            CameraPicker { image in
                pendingPhotoBatch = PendingPhotoBatch(images: [image])
            }
            .ignoresSafeArea()
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            if case let .success(urls) = result, let url = urls.first {
                Task { await viewModel.uploadFile(url: url) }
            }
        }
    }

    private var aiComposerStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        aiActionPill("✨ 智能回复") { Task { await fetchAIAssist(mode: "smart_reply") } }
                        aiActionPill("💡 话题推荐") { Task { await fetchAIAssist(mode: "topic_starters") } }
                        if hasText {
                            aiActionPill("✍️ 更专业") { Task { await fetchAIAssist(mode: "rewrite", tone: "professional") } }
                            aiActionPill("✍️ 更友好") { Task { await fetchAIAssist(mode: "rewrite", tone: "friendly") } }
                            aiActionPill("✍️ 更精简") { Task { await fetchAIAssist(mode: "rewrite", tone: "concise") } }
                            aiActionPill("🌐 译英文") { Task { await fetchAIAssist(mode: "rewrite", tone: "translate_en") } }
                        }
                    }
                }
                Button {
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.9)) { showAIAssist = false }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            if aiAssistLoading {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("AI 正在构思建议…").font(.caption).foregroundStyle(.secondary)
                }
            } else if let res = aiAssistResult {
                if let rewritten = res.rewrittenDraft, !rewritten.isEmpty {
                    Button {
                        viewModel.draftText = rewritten
                        showAIAssist = false
                        Haptics.light()
                    } label: {
                        Text("首选改写：\(rewritten)")
                            .font(.caption)
                            .multilineTextAlignment(.leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
                if !res.suggestions.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(res.suggestions, id: \.self) { item in
                                Button {
                                    viewModel.draftText = item
                                    showAIAssist = false
                                    Haptics.light()
                                } label: {
                                    Text(item)
                                        .font(.caption)
                                        .lineLimit(2)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Color(.tertiarySystemFill), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func aiActionPill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(accentColor.opacity(0.12), in: Capsule())
                .foregroundStyle(accentColor)
        }
        .buttonStyle(.plain)
        .disabled(aiAssistLoading)
    }

    private func fetchAIAssist(mode: String, tone: String = "") async {
        let token = AppState.shared.token
        guard !token.isEmpty else { return }
        aiAssistLoading = true
        defer { aiAssistLoading = false }
        do {
            aiAssistResult = try await AppState.shared.api.composerAssist(
                roomId: viewModel.roomId,
                mode: mode,
                draft: viewModel.draftText,
                tone: tone,
                replyToMessageId: viewModel.replyTarget?.id,
                token: token
            )
        } catch {
            AppState.shared.showToast("AI 建议暂不可用：\(error.localizedDescription)", icon: "sparkles", tint: .orange)
        }
    }

    private func uploadProgressBar(progress: Double, fileName: String) -> some View {
        VStack(spacing: 4) {
            HStack {
                Image(systemName: "arrow.up.circle.fill")
                    .foregroundStyle(accentColor)
                Text("正在上传 \(fileName)")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Spacer()
                Text("\(Int(progress * 100))%")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(accentColor)
            }
            ProgressView(value: progress, total: 1.0)
                .tint(accentColor)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(UIColor.secondarySystemBackground).opacity(0.9))
    }

    private func contextBanner(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accentColor)
                .frame(width: 24)

            RoundedRectangle(cornerRadius: 1.5)
                .fill(accentColor)
                .frame(width: 2.5, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accentColor)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                Haptics.selection()
                withAnimation(.spring(response: 0.24, dampingFraction: 0.9)) {
                    viewModel.cancelComposeContext()
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color(UIColor.secondarySystemBackground).opacity(0.85))
    }

    private var attachButton: some View {
        Menu {
            Button {
                Haptics.light()
                showPhotoPicker = true
            } label: {
                Label("相册图片（最多 9 张）", systemImage: "photo.on.rectangle.angled")
            }

            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button {
                    Haptics.light()
                    showCamera = true
                } label: {
                    Label("拍摄照片", systemImage: "camera")
                }
            }

            if UIPasteboard.general.hasImages {
                Button {
                    Haptics.light()
                    if let pasted = UIPasteboard.general.image {
                        pendingPhotoBatch = PendingPhotoBatch(images: [pasted])
                    }
                } label: {
                    Label("发送剪贴板图片", systemImage: "doc.on.clipboard")
                }
            }

            Button {
                Haptics.light()
                showFileImporter = true
            } label: {
                Label("选择文件", systemImage: "doc")
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 36, height: 36)
                .background(Color(UIColor.tertiarySystemFill), in: Circle())
        }
        .accessibilityLabel("发送图片或文件")
    }

    private var inputPill: some View {
        HStack(alignment: .bottom, spacing: 4) {
            NativeGrowingTextView(
                text: $viewModel.draftText,
                measuredHeight: $inputHeight,
                isFocused: $isInputFocused,
                isEmojiMode: $isEmojiMode,
                placeholder: viewModel.editingTarget != nil ? "编辑消息…" : "消息",
                accentColor: accentColor,
                emojiKeyboardHeight: keyboardHeightHint,
                onTextEdited: { viewModel.notifyTypingIfNeeded() },
                onSendFromHardwareKeyboard: { viewModel.sendTextOrSaveEdit() }
            )
            .frame(height: inputHeight)
            .padding(.leading, 4)

            Button {
                Haptics.selection()
                withAnimation(.spring(response: 0.25, dampingFraction: 0.88)) {
                    showAIAssist.toggle()
                }
                if showAIAssist && !hasText {
                    Task { await fetchAIAssist(mode: "smart_reply") }
                }
            } label: {
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(showAIAssist ? accentColor : .secondary)
                    .frame(width: 30, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("AI 智能回复与改写")

            Button {
                Haptics.selection()
                isEmojiMode.toggle()
                isInputFocused = true
            } label: {
                Image(systemName: isEmojiMode ? "keyboard" : "face.smiling")
                    .font(.system(size: 21))
                    .foregroundStyle(isEmojiMode ? accentColor : .secondary)
                    .frame(width: 34, height: 36)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 4)
            .accessibilityLabel(isEmojiMode ? "切换键盘" : "选择表情")
        }
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(UIColor.systemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color(UIColor.separator).opacity(0.45), lineWidth: 0.5)
        )
    }

    private var recordingStrip: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Color.red)
                .frame(width: 10, height: 10)
                .scaleEffect(0.85 + voiceManager.liveLevel * 0.5)

            Text(DateFormatting.formatDuration(ms: Int(voiceManager.recordingSeconds * 1000)))
                .font(.subheadline.monospacedDigit().weight(.semibold))

            Spacer()

            HStack(spacing: 4) {
                Image(systemName: "chevron.left")
                    .font(.caption.weight(.semibold))
                Text(isSlideCancelling ? "松开手指取消" : "左滑取消")
                    .font(.subheadline)
            }
            .foregroundStyle(isSlideCancelling ? .red : .secondary)
            .offset(x: slideOffset)
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .background(Color(UIColor.secondarySystemBackground), in: Capsule())
    }

    @ViewBuilder
    private var trailingActionButton: some View {
        if hasText || viewModel.editingTarget != nil {
            Button {
                viewModel.sendTextOrSaveEdit()
            } label: {
                Image(systemName: viewModel.editingTarget != nil ? "checkmark" : "arrow.up")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(accentColor, in: Circle())
            }
            .buttonStyle(TactilePressButtonStyle(scale: 0.9))
            .transition(.scale(scale: 0.85).combined(with: .opacity))
            .accessibilityLabel(viewModel.editingTarget != nil ? "保存修改" : "发送消息")
        } else {
            Image(systemName: "mic.fill")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(voiceManager.isRecording ? .white : .secondary)
                .frame(width: 36, height: 36)
                .background(
                    voiceManager.isRecording ? (isSlideCancelling ? Color.red : accentColor) : Color(UIColor.tertiarySystemFill),
                    in: Circle()
                )
                .scaleEffect(voiceManager.isRecording ? 1.2 : 1.0)
                .animation(.spring(response: 0.24, dampingFraction: 0.78), value: voiceManager.isRecording)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !voiceManager.isRecording {
                                pressStartDate = Date()
                                Haptics.medium()
                                Task { _ = await voiceManager.startRecording() }
                            }
                            let dx = min(0, value.translation.width)
                            slideOffset = max(-42, dx * 0.45)
                            let shouldCancel = dx < -64
                            if shouldCancel != isSlideCancelling {
                                isSlideCancelling = shouldCancel
                                if shouldCancel { Haptics.rigid() }
                            }
                        }
                        .onEnded { _ in
                            let elapsed = Date().timeIntervalSince(pressStartDate ?? Date())
                            pressStartDate = nil
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                slideOffset = 0
                            }
                            guard voiceManager.isRecording else { return }
                            if isSlideCancelling {
                                voiceManager.cancelRecording()
                                Haptics.warning()
                            } else if elapsed < 0.35 {
                                voiceManager.cancelRecording()
                                triggerMicTapHint()
                            } else if let result = voiceManager.finishRecording() {
                                Haptics.light()
                                Task {
                                    await viewModel.sendVoice(
                                        data: result.data,
                                        durationMs: result.durationMs,
                                        waveform: result.waveform
                                    )
                                }
                            }
                            isSlideCancelling = false
                        }
                )
                .accessibilityLabel("按住说话")
        }
    }

    private func triggerMicTapHint() {
        Haptics.selection()
        micHintTask?.cancel()
        withAnimation(.spring(response: 0.25, dampingFraction: 0.88)) {
            showMicHint = true
        }
        micHintTask = Task {
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.2)) { showMicHint = false }
            }
        }
    }
}

private struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage {
                parent.onImage(img)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
