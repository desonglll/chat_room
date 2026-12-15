import SwiftUI
import UIKit

/// Tactile press scale button style giving crisp, instant physical feedback (140ms spring).
struct TactilePressButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.78), value: configuration.isPressed)
    }
}

/// Subtle horizontal shake effect for inline auth/form error feedback.
struct ShakeEffect: GeometryEffect {
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        let translation = sin(animatableData * .pi * 4) * 7
        return ProjectionTransform(CGAffineTransform(translationX: translation, y: 0))
    }
}

/// Lightweight GPU-friendly shimmer modifier for skeleton loading rows.
struct ShimmerModifier: ViewModifier {
    @State private var phase: CGFloat = -0.6

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { geo in
                    LinearGradient(
                        colors: [.clear, .white.opacity(0.32), .clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .frame(width: geo.size.width * 0.7)
                    .offset(x: phase * geo.size.width * 1.6)
                }
                .clipped()
                .allowsHitTesting(false)
            }
            .onAppear {
                withAnimation(.linear(duration: 1.25).repeatForever(autoreverses: false)) {
                    phase = 1.2
                }
            }
    }
}

extension View {
    func shimmering() -> some View {
        modifier(ShimmerModifier())
    }
}

/// Calm Telegram-inspired atmospheric gradient canvas that gives bubbles subtle depth in light & dark mode.
struct ChatCanvasBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    let accentColor: Color

    var body: some View {
        ZStack {
            EchoColors.chatCanvas

            if colorScheme == .dark {
                RadialGradient(
                    colors: [accentColor.opacity(0.11), .clear],
                    center: .topTrailing,
                    startRadius: 20,
                    endRadius: 380
                )
                RadialGradient(
                    colors: [Color(red: 0.14, green: 0.22, blue: 0.34).opacity(0.16), .clear],
                    center: .bottomLeading,
                    startRadius: 30,
                    endRadius: 420
                )
            } else {
                LinearGradient(
                    colors: [
                        Color(red: 0.905, green: 0.935, blue: 0.965),
                        Color(red: 0.935, green: 0.953, blue: 0.942),
                        Color(red: 0.910, green: 0.938, blue: 0.958),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [accentColor.opacity(0.06), .clear],
                    center: .topLeading,
                    startRadius: 10,
                    endRadius: 360
                )
            }
        }
        .drawingGroup(opaque: true)
        .ignoresSafeArea()
    }
}

/// Animated Telegram 3-dot wave typing bubble shown smoothly at the bottom of the timeline.
struct AnimatedTypingBubble: View {
    let namesText: String

    @State private var activeDot = 0

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { idx in
                    Circle()
                        .fill(Color.secondary.opacity(activeDot == idx ? 0.9 : 0.35))
                        .frame(width: 6.5, height: 6.5)
                        .scaleEffect(activeDot == idx ? 1.18 : 0.88)
                        .animation(.easeInOut(duration: 0.32), value: activeDot)
                }
            }
            if !namesText.isEmpty {
                Text(namesText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .background(EchoColors.incomingBubble, in: BubbleShape(isOutgoing: false, showTail: true))
        .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(280))
                activeDot = (activeDot + 1) % 3
            }
        }
    }
}

struct LiveTypingPreviewBubble: View {
    let entries: [LiveTypingState]
    let isDirect: Bool
    let accentColor: Color

    @State private var activeDot = 0
    @State private var caretOn = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(entries) { entry in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        HStack(spacing: 3) {
                            ForEach(0..<3, id: \.self) { idx in
                                Circle()
                                    .fill(accentColor.opacity(activeDot == idx ? 0.95 : 0.3))
                                    .frame(width: 5.5, height: 5.5)
                                    .scaleEffect(activeDot == idx ? 1.15 : 0.85)
                                    .animation(.easeInOut(duration: 0.28), value: activeDot)
                            }
                        }
                        Text(isDirect ? "对方正在输入" : "\(entry.username) 正在输入")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accentColor)
                    }

                    if !entry.content.isEmpty {
                        HStack(alignment: .bottom, spacing: 2) {
                            Text(entry.content)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                            Rectangle()
                                .fill(accentColor)
                                .frame(width: 2, height: 15)
                                .opacity(caretOn ? 1 : 0)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .background(EchoColors.incomingBubble, in: BubbleShape(isOutgoing: false, showTail: true))
        .overlay(
            BubbleShape(isOutgoing: false, showTail: true)
                .stroke(accentColor.opacity(0.28), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(320))
                activeDot = (activeDot + 1) % 3
                caretOn.toggle()
            }
        }
    }
}

struct ToastPayload: Equatable, Identifiable {
    let id = UUID()
    let message: String
    let icon: String
    let tint: Color

    static func == (lhs: ToastPayload, rhs: ToastPayload) -> Bool {
        lhs.id == rhs.id
    }
}

struct InAppBannerPayload: Equatable, Identifiable {
    let id = UUID()
    let roomId: String
    let title: String
    let body: String
    let avatarEmoji: String
    let seed: String

    static func == (lhs: InAppBannerPayload, rhs: InAppBannerPayload) -> Bool {
        lhs.id == rhs.id
    }
}

struct ToastBannerView: View {
    let toast: ToastPayload
    let onDismiss: () -> Void

    @State private var dragY: CGFloat = 0

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: toast.icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(toast.tint)
            Text(toast.message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color(UIColor.separator).opacity(0.35), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.14), radius: 14, y: 6)
        .offset(y: min(0, dragY))
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { val in
                    if val.translation.height < 0 { dragY = val.translation.height }
                }
                .onEnded { val in
                    if val.translation.height < -24 || val.predictedEndTranslation.height < -60 {
                        onDismiss()
                    } else {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { dragY = 0 }
                    }
                }
        )
    }
}

/// Telegram-style floating glass banner for incoming messages while viewing another chat.
struct InAppNotificationBanner: View {
    let banner: InAppBannerPayload
    let onTap: () -> Void
    let onDismiss: () -> Void

    @State private var dragY: CGFloat = 0

    var body: some View {
        Button {
            Haptics.light()
            onTap()
        } label: {
            HStack(spacing: 12) {
                AvatarView(
                    title: banner.title,
                    avatarEmoji: banner.avatarEmoji,
                    seed: banner.seed,
                    size: 42
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(banner.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer()
                        Text("刚刚")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(banner.body)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color(UIColor.separator).opacity(0.35), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.16), radius: 16, y: 6)
        }
        .buttonStyle(TactilePressButtonStyle(scale: 0.98))
        .padding(.horizontal, 12)
        .offset(y: min(0, dragY))
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { val in
                    if val.translation.height < 0 { dragY = val.translation.height }
                }
                .onEnded { val in
                    if val.translation.height < -24 || val.predictedEndTranslation.height < -70 {
                        onDismiss()
                    } else {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { dragY = 0 }
                    }
                }
        )
    }
}
