import SwiftUI
import UIKit

struct PendingPhotoBatch: Identifiable {
    let id = UUID()
    var images: [UIImage]
}

/// Telegram-style pre-send photo preview sheet:
/// swipe through 1–9 selected photos, remove individual ones, toggle HD Original vs 1600px Saver, and add a caption.
struct MediaPreviewSheet: View {
    @State private var images: [UIImage]
    @State private var currentIndex = 0
    @State private var caption = ""
    @State private var sendOriginal: Bool
    let accentColor: Color
    let onSend: ([UIImage], String, Bool) -> Void

    @Environment(\.dismiss) private var dismiss

    init(
        images: [UIImage],
        defaultCompress: Bool,
        accentColor: Color,
        onSend: @escaping ([UIImage], String, Bool) -> Void
    ) {
        self._images = State(initialValue: images)
        self._sendOriginal = State(initialValue: !defaultCompress)
        self.accentColor = accentColor
        self.onSend = onSend
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar

                TabView(selection: $currentIndex) {
                    ForEach(Array(images.enumerated()), id: \.offset) { idx, img in
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(.horizontal, 8)
                            .tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                if images.count > 1 {
                    thumbnailStrip
                }

                bottomCaptionBar
            }
        }
        .preferredColorScheme(.dark)
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                Haptics.light()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(TactilePressButtonStyle(scale: 0.9))

            if images.count > 1 {
                Text("\(currentIndex + 1) / \(images.count)")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
            } else {
                Text("发送图片")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
            }

            Spacer()

            Button {
                Haptics.selection()
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    sendOriginal.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: sendOriginal ? "checkmark.circle.fill" : "circle")
                        .font(.subheadline)
                    Text(sendOriginal ? "原图" : "省流压缩")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(sendOriginal ? .white : .white.opacity(0.85))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(sendOriginal ? accentColor : Color.white.opacity(0.14), in: Capsule())
            }
            .buttonStyle(TactilePressButtonStyle(scale: 0.94))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var thumbnailStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(images.enumerated()), id: \.offset) { idx, img in
                    ZStack(alignment: .topTrailing) {
                        Button {
                            Haptics.selection()
                            withAnimation(.easeOut(duration: 0.2)) {
                                currentIndex = idx
                            }
                        } label: {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 54, height: 54)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(idx == currentIndex ? accentColor : .clear, lineWidth: 2)
                                )
                        }
                        .buttonStyle(.plain)

                        Button {
                            Haptics.light()
                            images.remove(at: idx)
                            if images.isEmpty {
                                dismiss()
                            } else if currentIndex >= images.count {
                                currentIndex = images.count - 1
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.white, .black.opacity(0.7))
                        }
                        .offset(x: 4, y: -4)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private var bottomCaptionBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("添加图片说明（选填）…", text: $caption, axis: .vertical)
                .font(.system(size: 16))
                .lineLimit(1...4)
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 20, style: .continuous))

            Button {
                Haptics.medium()
                let batch = images
                let text = caption.trimmingCharacters(in: .whitespacesAndNewlines)
                let compress = !sendOriginal
                dismiss()
                onSend(batch, text, compress)
            } label: {
                ZStack {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 40, height: 40)
                    Image(systemName: "arrow.up")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .buttonStyle(TactilePressButtonStyle(scale: 0.9))
            .disabled(images.isEmpty)
            .accessibilityLabel("确认发送图片")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.black.opacity(0.85))
    }
}
