import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct NativeChatComposer: View {
    @Bindable var viewModel: ChatViewModel
    let accentColor: Color
    var isInputFocused: FocusState<Bool>.Binding

    @State private var showEmojiTray = false
    @State private var showPhotoPicker = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showFileImporter = false
    @State private var isSlideCancelling = false

    private let voiceManager = VoiceManager.shared

    private let quickEmojiGroups: [(String, [String])] = [
        ("常用", ["😀", "😂", "🥹", "😍", "🥰", "😎", "🤔", "😭", "😡", "🤯", "🥳", "😴", "👍", "👎", "👏", "🙏", "🤝", "❤️", "🔥", "🎉", "✨", "💯", "👌", "🫡"]),
        ("手势与表情", ["🙌", "💪", "✌️", "🤞", "🫶", "👀", "🙈", "🤷", "🤦", "😇", "😈", "🤡", "👻", "💀", "🌟", "⚡", "🍀", "☕️", "🍺", "🎂", "🚀", "📌", "🔒", "✅"]),
    ]

    private var hasText: Bool {
        !viewModel.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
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
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            if showEmojiTray {
                emojiTrayView
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(.bar)
        .overlay(alignment: .top) {
            Divider().opacity(0.55)
        }
        .photosPicker(
            isPresented: $showPhotoPicker,
            selection: $selectedPhotoItem,
            matching: .images,
            photoLibrary: .shared()
        )
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            selectedPhotoItem = nil
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    await viewModel.uploadPhoto(image)
                }
            }
        }
        .sheet(isPresented: $showCamera) {
            CameraPicker { image in
                Task { await viewModel.uploadPhoto(image) }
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
        .onChange(of: isInputFocused.wrappedValue) { _, focused in
            if focused && showEmojiTray {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) {
                    showEmojiTray = false
                }
            }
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
                withAnimation(.spring(response: 0.25, dampingFraction: 0.9)) {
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
                Label("相册图片", systemImage: "photo.on.rectangle")
            }

            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button {
                    Haptics.light()
                    showCamera = true
                } label: {
                    Label("拍摄照片", systemImage: "camera")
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
        HStack(alignment: .bottom, spacing: 6) {
            TextField("消息", text: $viewModel.draftText, axis: .vertical)
                .font(.system(size: 16.5))
                .lineLimit(1...6)
                .focused(isInputFocused)
                .padding(.leading, 12)
                .padding(.vertical, 8)
                .onChange(of: viewModel.draftText) { _, _ in
                    viewModel.notifyTypingIfNeeded()
                }

            Button {
                Haptics.selection()
                if showEmojiTray {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.9)) {
                        showEmojiTray = false
                    }
                    isInputFocused.wrappedValue = true
                } else {
                    isInputFocused.wrappedValue = false
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.9)) {
                        showEmojiTray = true
                    }
                }
            } label: {
                Image(systemName: showEmojiTray ? "keyboard" : "face.smiling")
                    .font(.system(size: 21))
                    .foregroundStyle(showEmojiTray ? accentColor : .secondary)
                    .frame(width: 34, height: 36)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 4)
            .accessibilityLabel(showEmojiTray ? "切换键盘" : "选择表情")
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
                .scaleEffect(0.85 + voiceManager.liveLevel * 0.45)

            Text(DateFormatting.formatDuration(ms: Int(voiceManager.recordingSeconds * 1000)))
                .font(.subheadline.monospacedDigit().weight(.semibold))

            Spacer()

            Text(isSlideCancelling ? "松开手指取消" : "← 左滑取消")
                .font(.subheadline)
                .foregroundStyle(isSlideCancelling ? .red : .secondary)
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
            .transition(.scale.combined(with: .opacity))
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
                .scaleEffect(voiceManager.isRecording ? 1.18 : 1.0)
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: voiceManager.isRecording)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !voiceManager.isRecording {
                                Haptics.medium()
                                Task { _ = await voiceManager.startRecording() }
                            }
                            isSlideCancelling = value.translation.width < -64
                        }
                        .onEnded { _ in
                            guard voiceManager.isRecording else { return }
                            if isSlideCancelling {
                                voiceManager.cancelRecording()
                                Haptics.warning()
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

    private var emojiTrayView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(quickEmojiGroups, id: \.0) { sectionTitle, emojis in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(sectionTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)

                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 8), spacing: 10) {
                            ForEach(emojis, id: \.self) { emoji in
                                Button {
                                    Haptics.selection()
                                    viewModel.draftText.append(emoji)
                                } label: {
                                    Text(emoji)
                                        .font(.system(size: 28))
                                        .frame(height: 36)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(14)
        }
        .frame(height: 236)
        .background(Color(UIColor.secondarySystemBackground))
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
