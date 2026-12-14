import SwiftUI
import UIKit

/// Native UIKit UITextView backing the chat composer:
/// - Smooth 1..6 line dynamic height without SwiftUI TextField vertical-axis jumps
/// - Cursor-accurate emoji insertion and deletion (`insertText` / `deleteBackward`)
/// - True native `inputView` Emoji keyboard swap (`reloadInputViews()`) at the exact keyboard height,
///   eliminating double-stack bounce and enabling iOS interactive swipe-down dismissal on the emoji tray.
struct NativeGrowingTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var measuredHeight: CGFloat
    @Binding var isFocused: Bool
    @Binding var isEmojiMode: Bool
    let placeholder: String
    let accentColor: Color
    let emojiKeyboardHeight: CGFloat
    let onTextEdited: () -> Void
    let onSendFromHardwareKeyboard: () -> Void

    static let minHeight: CGFloat = 36
    static let maxHeight: CGFloat = 132

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> EchoComposerTextView {
        let tv = EchoComposerTextView()
        tv.delegate = context.coordinator
        tv.backgroundColor = .clear
        tv.font = .systemFont(ofSize: 16.5)
        tv.textColor = .label
        tv.tintColor = UIColor(accentColor)
        tv.isScrollEnabled = false
        tv.showsVerticalScrollIndicator = true
        tv.textContainerInset = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 4)
        tv.textContainer.lineFragmentPadding = 4
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.setContentHuggingPriority(.defaultHigh, for: .vertical)
        tv.placeholderText = placeholder
        tv.onHardwareEnter = onSendFromHardwareKeyboard
        tv.accessibilityLabel = placeholder
        context.coordinator.textView = tv
        return tv
    }

    func updateUIView(_ uiView: EchoComposerTextView, context: Context) {
        context.coordinator.parent = self
        uiView.placeholderText = placeholder
        uiView.tintColor = UIColor(accentColor)

        if uiView.text != text && uiView.markedTextRange == nil {
            uiView.text = text
            uiView.updatePlaceholderVisibility()
            context.coordinator.recalculateHeight(uiView)
        }

        // Handle Emoji <-> System keyboard swap natively via `inputView` + `reloadInputViews()`.
        if isEmojiMode {
            let desiredHeight = max(256, emojiKeyboardHeight)
            let inputContainer = context.coordinator.ensureEmojiInputView(
                height: desiredHeight,
                accentColor: accentColor
            )
            if uiView.inputView !== inputContainer {
                uiView.inputView = inputContainer
                if uiView.isFirstResponder {
                    uiView.reloadInputViews()
                }
            }
            if !uiView.isFirstResponder {
                uiView.becomeFirstResponder()
            }
        } else {
            if uiView.inputView != nil {
                uiView.inputView = nil
                if uiView.isFirstResponder {
                    uiView.reloadInputViews()
                }
            }
            if isFocused && !uiView.isFirstResponder {
                uiView.becomeFirstResponder()
            } else if !isFocused && uiView.isFirstResponder {
                uiView.resignFirstResponder()
            }
        }

        context.coordinator.recalculateHeight(uiView)
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: NativeGrowingTextView
        weak var textView: EchoComposerTextView?
        private var emojiHosting: UIHostingController<NativeEmojiKeyboardView>?
        private var emojiInputView: UIInputView?
        private var cachedEmojiHeight: CGFloat = 0

        init(parent: NativeGrowingTextView) {
            self.parent = parent
        }

        func ensureEmojiInputView(height: CGFloat, accentColor: Color) -> UIInputView {
            let root = NativeEmojiKeyboardView(
                accentColor: accentColor,
                onInsert: { [weak self] emoji in
                    guard let self, let tv = self.textView else { return }
                    tv.insertText(emoji)
                    self.textViewDidChange(tv)
                },
                onBackspace: { [weak self] in
                    guard let self, let tv = self.textView else { return }
                    tv.deleteBackward()
                    self.textViewDidChange(tv)
                }
            )

            if let existing = emojiInputView, abs(cachedEmojiHeight - height) < 4 {
                emojiHosting?.rootView = root
                return existing
            }

            let frame = CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: height)
            let container = UIInputView(frame: frame, inputViewStyle: .keyboard)
            container.allowsSelfSizing = false
            container.autoresizingMask = [.flexibleWidth]

            let host = UIHostingController(rootView: root)
            host.view.backgroundColor = .clear
            host.view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(host.view)
            NSLayoutConstraint.activate([
                host.view.topAnchor.constraint(equalTo: container.topAnchor),
                host.view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                host.view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                host.view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ])

            self.emojiHosting = host
            self.emojiInputView = container
            self.cachedEmojiHeight = height
            return container
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            if !parent.isFocused {
                parent.isFocused = true
            }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            if parent.isFocused {
                parent.isFocused = false
            }
            if parent.isEmojiMode {
                parent.isEmojiMode = false
            }
        }

        func textViewDidChange(_ textView: UITextView) {
            if let tv = textView as? EchoComposerTextView {
                tv.updatePlaceholderVisibility()
            }
            let updated = textView.text ?? ""
            if parent.text != updated {
                parent.text = updated
                parent.onTextEdited()
            }
            recalculateHeight(textView)
        }

        func recalculateHeight(_ textView: UITextView) {
            let width = textView.bounds.width
            guard width > 20 else { return }
            let fitting = textView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
            let clamped = min(max(ceil(fitting), NativeGrowingTextView.minHeight), NativeGrowingTextView.maxHeight)
            let shouldScroll = fitting > NativeGrowingTextView.maxHeight + 1
            if textView.isScrollEnabled != shouldScroll {
                textView.isScrollEnabled = shouldScroll
            }
            if abs(parent.measuredHeight - clamped) > 0.5 {
                DispatchQueue.main.async { [weak self] in
                    self?.parent.measuredHeight = clamped
                }
            }
        }
    }
}

final class EchoComposerTextView: UITextView {
    private let placeholderLabel = UILabel()
    var onHardwareEnter: (() -> Void)?

    var placeholderText: String = "消息" {
        didSet {
            placeholderLabel.text = placeholderText
        }
    }

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        setupPlaceholder()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupPlaceholder()
    }

    private func setupPlaceholder() {
        placeholderLabel.font = .systemFont(ofSize: 16.5)
        placeholderLabel.textColor = .placeholderText
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholderLabel)
        NSLayoutConstraint.activate([
            placeholderLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            placeholderLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),
        ])
    }

    func updatePlaceholderVisibility() {
        placeholderLabel.isHidden = !text.isEmpty
    }

    override var text: String! {
        didSet { updatePlaceholderVisibility() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updatePlaceholderVisibility()
    }
}

struct NativeEmojiKeyboardView: View {
    let accentColor: Color
    let onInsert: (String) -> Void
    let onBackspace: () -> Void

    @State private var selectedCategory = 0
    @State private var recentEmojis: [String] =
        UserDefaults.standard.stringArray(forKey: "echo.recentEmojis")
        ?? ["😀", "😂", "❤️", "👍", "🔥", "🎉", "🥹", "🙏"]

    private let categories: [(icon: String, title: String, emojis: [String])] = [
        ("face.smiling", "表情", ["😀", "😃", "😄", "😁", "😆", "😅", "🤣", "😂", "🙂", "😉", "😊", "😇", "🥰", "😍", "🤩", "😘", "🥹", "😋", "😜", "🤪", "😎", "🥳", "🤔", "🫡", "😐", "🙄", "😴", "😭", "😤", "😡", "🤯", "😱"]),
        ("hand.thumbsup", "手势", ["👍", "👎", "👏", "🙌", "🤝", "🙏", "💪", "✌️", "🤞", "🫶", "👌", "🤌", "👋", "🤟", "👀", "🙈", "🤷", "🤦", "❤️", "🧡", "💛", "💚", "💙", "💜", "🖤", "🤍", "💔", "❤️‍🔥", "💯", "✨", "🔥", "🎉"]),
        ("cup.and.saucer", "生活", ["☕️", "🧋", "🍺", "🥂", "🍰", "🎂", "🍕", "🍜", "🍣", "🍎", "🍓", "🍀", "🌸", "🌞", "🌙", "⭐️", "⚡️", "🌈", "🚀", "✈️", "🚗", "🏠", "📱", "💻", "🎧", "📷", "🎮", "⚽️", "🏀", "🎵", "📚", "🎁"]),
        ("checkmark.seal", "符号", ["✅", "❌", "⚠️", "❗️", "❓", "📌", "📍", "🔒", "🔓", "🔔", "🔕", "💬", "📢", "💡", "🔍", "📎", "🗂️", "📝", "📅", "⏰", "⏳", "🏁", "🎯", "🏆"]),
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if selectedCategory == 0 && !recentEmojis.isEmpty {
                        emojiGrid(title: "最近使用", emojis: recentEmojis)
                    }
                    let cat = categories[selectedCategory]
                    emojiGrid(title: cat.title, emojis: cat.emojis)
                }
                .padding(14)
            }

            Divider().opacity(0.4)

            HStack(spacing: 6) {
                ForEach(Array(categories.enumerated()), id: \.offset) { idx, cat in
                    Button {
                        Haptics.selection()
                        selectedCategory = idx
                    } label: {
                        Image(systemName: cat.icon)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(selectedCategory == idx ? accentColor : .secondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(
                                selectedCategory == idx ? accentColor.opacity(0.14) : .clear,
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    Haptics.light()
                    onBackspace()
                } label: {
                    Image(systemName: "delete.left")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 36)
                }
                .buttonStyle(TactilePressButtonStyle(scale: 0.9))
                .accessibilityLabel("退格删除")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(Color(UIColor.secondarySystemBackground))
    }

    private func emojiGrid(title: String, emojis: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 8), spacing: 10) {
                ForEach(emojis, id: \.self) { emoji in
                    Button {
                        Haptics.selection()
                        onInsert(emoji)
                        recordRecent(emoji)
                    } label: {
                        Text(emoji)
                            .font(.system(size: 28))
                            .frame(height: 36)
                    }
                    .buttonStyle(TactilePressButtonStyle(scale: 0.86))
                }
            }
        }
    }

    private func recordRecent(_ emoji: String) {
        var next = recentEmojis.filter { $0 != emoji }
        next.insert(emoji, at: 0)
        if next.count > 16 { next = Array(next.prefix(16)) }
        recentEmojis = next
        UserDefaults.standard.set(next, forKey: "echo.recentEmojis")
    }
}
