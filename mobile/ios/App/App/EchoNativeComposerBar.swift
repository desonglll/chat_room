import UIKit

/// Live theme tokens passed from Web CSS custom properties so the native iOS
/// composer bar matches Day / Night / Accent themes pixel-for-pixel.
struct NativeComposerTheme: Sendable {
    var bg: UIColor
    var surface: UIColor
    var fieldBg: UIColor
    var text: UIColor
    var secondaryText: UIColor
    var accent: UIColor
    var divider: UIColor
    var danger: UIColor
    var isDark: Bool

    static let defaultDark = NativeComposerTheme(
        bg: UIColor(hex: "#181818") ?? .black,
        surface: UIColor(hex: "#212121") ?? .secondarySystemBackground,
        fieldBg: UIColor(hex: "#2c2c2e") ?? .tertiarySystemBackground,
        text: .white,
        secondaryText: UIColor(hex: "#aaaaaa") ?? .secondaryLabel,
        accent: UIColor(hex: "#8774e1") ?? .systemBlue,
        divider: UIColor(hex: "#0f0f0f") ?? .separator,
        danger: UIColor(hex: "#ff595a") ?? .systemRed,
        isDark: true
    )

    static let defaultLight = NativeComposerTheme(
        bg: .white,
        surface: .white,
        fieldBg: UIColor(hex: "#f1f3f5") ?? .secondarySystemBackground,
        text: .black,
        secondaryText: UIColor(hex: "#707579") ?? .secondaryLabel,
        accent: UIColor(hex: "#3390ec") ?? .systemBlue,
        divider: UIColor(hex: "#dfe1e5") ?? .separator,
        danger: UIColor(hex: "#dc2e2f") ?? .systemRed,
        isDark: false
    )

    static func parse(_ raw: [String: Any]?) -> NativeComposerTheme? {
        guard let raw else { return nil }
        let isDark = (raw["isDark"] as? Bool) ?? true
        let fallback = isDark ? defaultDark : defaultLight
        return NativeComposerTheme(
            bg: UIColor(hex: raw["bg"] as? String) ?? fallback.bg,
            surface: UIColor(hex: raw["surface"] as? String) ?? fallback.surface,
            fieldBg: UIColor(hex: raw["fieldBg"] as? String) ?? fallback.fieldBg,
            text: UIColor(hex: raw["text"] as? String) ?? (isDark ? .white : .black),
            secondaryText: UIColor(hex: raw["secondaryText"] as? String) ?? fallback.secondaryText,
            accent: UIColor(hex: raw["accent"] as? String) ?? fallback.accent,
            divider: UIColor(hex: raw["divider"] as? String) ?? fallback.divider,
            danger: UIColor(hex: raw["danger"] as? String) ?? fallback.danger,
            isDark: isDark
        )
    }
}

struct NativeComposerConfig {
    var visible: Bool
    var chatId: String?
    var text: String?
    var placeholder: String
    var mode: String // "none" | "reply" | "edit" | "forward"
    var barTitle: String
    var barBody: String
    var canSend: Bool
    var canEdit: Bool
    var overLimit: Bool
    var charCounter: String
    var emojiOpen: Bool
    var attachEnabled: Bool
    var theme: NativeComposerTheme?
}

/// Telegram iOS-parity native composer bar built with UIKit:
/// - Translucent `UIVisualEffectView` glass chrome + 0.5pt hairline divider
/// - Optional Reply / Edit / Forward banner with tap-to-jump & cancel
/// - Rounded capsule `UITextView` growing smoothly 1..5 lines with full CJK IME support
/// - Morphing Send / Save / Mic button with haptic feedback & long-press silent/schedule menu
@MainActor
final class EchoNativeComposerBar: UIView {
    var onTextChange: ((String, Int, Int) -> Void)?
    var onSend: ((String) -> Void)?
    var onAction: ((String) -> Void)?
    var onHeightChange: (() -> Void)?

    private var theme: NativeComposerTheme = .defaultDark
    private var currentChatId: String?
    private var mode: String = "none"
    private var canSend = true
    private var canEdit = true
    private var overLimit = false
    private var emojiOpen = false
    private var showingSendIcon = false
    private var isApplyingExternalUpdate = false
    private var keyboardVisible = false
    private var lastReportedHeight: CGFloat = 0

    private let minTextHeight: CGFloat = 36
    private let maxTextHeight: CGFloat = 120

    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterialDark))
    private let tintOverlay = UIView()
    private let topDivider = UIView()
    private let rootStack = UIStackView()

    // Reply / Edit / Forward banner
    private let bannerContainer = UIView()
    private let bannerStripe = UIView()
    private let bannerTitleLabel = UILabel()
    private let bannerBodyLabel = UILabel()
    private let bannerCloseButton = UIButton(type: .system)

    // Main input row
    private let inputRow = UIView()
    private let attachButton = UIButton(type: .system)
    private let pillView = UIView()
    private let textView = UITextView()
    private let placeholderLabel = UILabel()
    private let counterLabel = UILabel()
    private let emojiButton = UIButton(type: .system)
    private let actionButton = UIButton(type: .system)

    private var textHeightConstraint: NSLayoutConstraint!
    private var rootBottomConstraint: NSLayoutConstraint!
    private var attachWidthConstraint: NSLayoutConstraint!
    private var pillLeadingToAttach: NSLayoutConstraint!
    private var pillLeadingToEdge: NSLayoutConstraint!

    private let lightHaptic = UIImpactFeedbackGenerator(style: .light)
    private let mediumHaptic = UIImpactFeedbackGenerator(style: .medium)

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupHierarchy()
        applyTheme(.defaultDark)
        updateActionButton(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        updateBottomPadding()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height.rounded()
        if abs(h - lastReportedHeight) >= 1 {
            lastReportedHeight = h
            onHeightChange?()
        }
    }

    func setKeyboardVisible(_ visible: Bool) {
        guard keyboardVisible != visible else { return }
        keyboardVisible = visible
        updateBottomPadding()
    }

    func apply(config: NativeComposerConfig) {
        if let newTheme = config.theme {
            applyTheme(newTheme)
        }
        let chatChanged = config.chatId != nil && config.chatId != currentChatId
        if let chatId = config.chatId {
            currentChatId = chatId
        }
        mode = config.mode
        canSend = config.canSend
        canEdit = config.canEdit
        overLimit = config.overLimit
        emojiOpen = config.emojiOpen
        placeholderLabel.text = config.placeholder.isEmpty ? "消息" : config.placeholder

        if let incomingText = config.text {
            // Sync text on chat switch or when text diverges while no IME composition is active.
            let hasMarked = textView.markedTextRange != nil
            if chatChanged || (!hasMarked && textView.text != incomingText) {
                setText(incomingText, selectionStart: nil, selectionEnd: nil)
            }
        }

        // Banner
        let showBanner = config.mode != "none" && (!config.barTitle.isEmpty || !config.barBody.isEmpty)
        bannerContainer.isHidden = !showBanner
        bannerTitleLabel.text = config.barTitle
        bannerBodyLabel.text = config.barBody

        // Attach visibility (hidden during edit)
        let showAttach = config.attachEnabled && config.mode != "edit"
        attachButton.isHidden = !showAttach
        attachWidthConstraint.constant = showAttach ? 36 : 0
        pillLeadingToAttach.isActive = showAttach
        pillLeadingToEdge.isActive = !showAttach

        // Character counter
        counterLabel.isHidden = config.charCounter.isEmpty
        counterLabel.text = config.charCounter
        counterLabel.textColor = config.overLimit ? theme.danger : theme.secondaryText

        // Emoji ↔ Keyboard toggle icon
        let emojiSymbol = emojiOpen ? "keyboard" : "face.smiling"
        emojiButton.setImage(
            UIImage(systemName: emojiSymbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)),
            for: .normal
        )
        emojiButton.tintColor = emojiOpen ? theme.accent : theme.secondaryText

        updatePlaceholder()
        updateTextHeight()
        updateActionButton(animated: true)
    }

    func setText(_ newText: String, selectionStart: Int?, selectionEnd: Int?) {
        if textView.markedTextRange != nil && textView.text == newText {
            return
        }
        isApplyingExternalUpdate = true
        textView.text = newText
        let utf16Len = (newText as NSString).length
        let start = max(0, min(selectionStart ?? utf16Len, utf16Len))
        let end = max(start, min(selectionEnd ?? start, utf16Len))
        textView.selectedRange = NSRange(location: start, length: end - start)
        isApplyingExternalUpdate = false
        updatePlaceholder()
        updateTextHeight()
        updateActionButton(animated: true)
    }

    func focusInput() {
        if !textView.isFirstResponder {
            textView.becomeFirstResponder()
        }
    }

    func blurInput() {
        if textView.isFirstResponder {
            textView.resignFirstResponder()
        }
    }

    var isInputFocused: Bool {
        textView.isFirstResponder
    }

    // MARK: - Layout Setup

    private func setupHierarchy() {
        clipsToBounds = false

        blurView.translatesAutoresizingMaskIntoConstraints = false
        tintOverlay.translatesAutoresizingMaskIntoConstraints = false
        topDivider.translatesAutoresizingMaskIntoConstraints = false
        rootStack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(blurView)
        addSubview(tintOverlay)
        addSubview(topDivider)
        addSubview(rootStack)

        rootStack.axis = .vertical
        rootStack.spacing = 4
        rootStack.alignment = .fill

        setupBanner()
        setupInputRow()

        rootStack.addArrangedSubview(bannerContainer)
        rootStack.addArrangedSubview(inputRow)

        rootBottomConstraint = rootStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)

        NSLayoutConstraint.activate([
            blurView.topAnchor.constraint(equalTo: topAnchor),
            blurView.leadingAnchor.constraint(equalTo: leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: trailingAnchor),
            blurView.bottomAnchor.constraint(equalTo: bottomAnchor),

            tintOverlay.topAnchor.constraint(equalTo: topAnchor),
            tintOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            tintOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            tintOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),

            topDivider.topAnchor.constraint(equalTo: topAnchor),
            topDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
            topDivider.heightAnchor.constraint(equalToConstant: 0.5),

            rootStack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            rootBottomConstraint,
        ])
    }

    private func setupBanner() {
        bannerContainer.isHidden = true
        bannerContainer.translatesAutoresizingMaskIntoConstraints = false

        bannerStripe.translatesAutoresizingMaskIntoConstraints = false
        bannerStripe.layer.cornerRadius = 1.5

        let textStack = UIStackView(arrangedSubviews: [bannerTitleLabel, bannerBodyLabel])
        textStack.axis = .vertical
        textStack.spacing = 1
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.isUserInteractionEnabled = true
        textStack.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleBannerTap)))

        bannerTitleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        bannerTitleLabel.numberOfLines = 1
        bannerBodyLabel.font = .systemFont(ofSize: 13, weight: .regular)
        bannerBodyLabel.numberOfLines = 1
        bannerBodyLabel.lineBreakMode = .byTruncatingTail

        bannerCloseButton.translatesAutoresizingMaskIntoConstraints = false
        bannerCloseButton.setImage(
            UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)),
            for: .normal
        )
        bannerCloseButton.accessibilityLabel = "取消"
        bannerCloseButton.addTarget(self, action: #selector(handleBannerClose), for: .touchUpInside)

        bannerContainer.addSubview(bannerStripe)
        bannerContainer.addSubview(textStack)
        bannerContainer.addSubview(bannerCloseButton)

        NSLayoutConstraint.activate([
            bannerStripe.leadingAnchor.constraint(equalTo: bannerContainer.leadingAnchor, constant: 8),
            bannerStripe.topAnchor.constraint(equalTo: bannerContainer.topAnchor, constant: 4),
            bannerStripe.bottomAnchor.constraint(equalTo: bannerContainer.bottomAnchor, constant: -4),
            bannerStripe.widthAnchor.constraint(equalToConstant: 3),

            textStack.leadingAnchor.constraint(equalTo: bannerStripe.trailingAnchor, constant: 8),
            textStack.topAnchor.constraint(equalTo: bannerContainer.topAnchor, constant: 2),
            textStack.bottomAnchor.constraint(equalTo: bannerContainer.bottomAnchor, constant: -2),
            textStack.trailingAnchor.constraint(equalTo: bannerCloseButton.leadingAnchor, constant: -6),

            bannerCloseButton.trailingAnchor.constraint(equalTo: bannerContainer.trailingAnchor, constant: -2),
            bannerCloseButton.centerYAnchor.constraint(equalTo: bannerContainer.centerYAnchor),
            bannerCloseButton.widthAnchor.constraint(equalToConstant: 34),
            bannerCloseButton.heightAnchor.constraint(equalToConstant: 34),
        ])
    }

    private func setupInputRow() {
        inputRow.translatesAutoresizingMaskIntoConstraints = false

        attachButton.translatesAutoresizingMaskIntoConstraints = false
        attachButton.setImage(
            UIImage(systemName: "paperclip", withConfiguration: UIImage.SymbolConfiguration(pointSize: 21, weight: .medium)),
            for: .normal
        )
        attachButton.accessibilityLabel = "附件"
        attachButton.addTarget(self, action: #selector(handleAttachTap), for: .touchUpInside)

        pillView.translatesAutoresizingMaskIntoConstraints = false
        pillView.layer.cornerRadius = 19
        pillView.layer.borderWidth = 0.5

        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.backgroundColor = .clear
        textView.font = .systemFont(ofSize: 16, weight: .regular)
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 6, bottom: 8, right: 2)
        textView.textContainer.lineFragmentPadding = 4
        textView.isScrollEnabled = false
        textView.showsVerticalScrollIndicator = false
        textView.returnKeyType = .default
        textView.autocorrectionType = .default
        textView.accessibilityLabel = "消息输入框"
        textView.delegate = self

        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.font = .systemFont(ofSize: 16, weight: .regular)
        placeholderLabel.text = "消息"
        placeholderLabel.isUserInteractionEnabled = false

        counterLabel.translatesAutoresizingMaskIntoConstraints = false
        counterLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        counterLabel.isHidden = true
        counterLabel.setContentHuggingPriority(.required, for: .horizontal)
        counterLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        emojiButton.translatesAutoresizingMaskIntoConstraints = false
        emojiButton.setImage(
            UIImage(systemName: "face.smiling", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)),
            for: .normal
        )
        emojiButton.accessibilityLabel = "表情"
        emojiButton.addTarget(self, action: #selector(handleEmojiTap), for: .touchUpInside)

        actionButton.translatesAutoresizingMaskIntoConstraints = false
        actionButton.layer.cornerRadius = 18
        actionButton.addTarget(self, action: #selector(handleActionTap), for: .touchUpInside)
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleActionLongPress(_:)))
        longPress.minimumPressDuration = 0.45
        actionButton.addGestureRecognizer(longPress)

        pillView.addSubview(textView)
        pillView.addSubview(placeholderLabel)
        pillView.addSubview(counterLabel)
        pillView.addSubview(emojiButton)

        inputRow.addSubview(attachButton)
        inputRow.addSubview(pillView)
        inputRow.addSubview(actionButton)

        textHeightConstraint = textView.heightAnchor.constraint(equalToConstant: minTextHeight)
        attachWidthConstraint = attachButton.widthAnchor.constraint(equalToConstant: 36)
        pillLeadingToAttach = pillView.leadingAnchor.constraint(equalTo: attachButton.trailingAnchor, constant: 6)
        pillLeadingToEdge = pillView.leadingAnchor.constraint(equalTo: inputRow.leadingAnchor)

        NSLayoutConstraint.activate([
            attachButton.leadingAnchor.constraint(equalTo: inputRow.leadingAnchor),
            attachButton.bottomAnchor.constraint(equalTo: inputRow.bottomAnchor, constant: -1),
            attachWidthConstraint,
            attachButton.heightAnchor.constraint(equalToConstant: 36),

            pillLeadingToAttach,
            pillView.topAnchor.constraint(equalTo: inputRow.topAnchor),
            pillView.bottomAnchor.constraint(equalTo: inputRow.bottomAnchor),
            pillView.trailingAnchor.constraint(equalTo: actionButton.leadingAnchor, constant: -6),

            textView.topAnchor.constraint(equalTo: pillView.topAnchor, constant: 1),
            textView.bottomAnchor.constraint(equalTo: pillView.bottomAnchor, constant: -1),
            textView.leadingAnchor.constraint(equalTo: pillView.leadingAnchor, constant: 6),
            textView.trailingAnchor.constraint(equalTo: counterLabel.leadingAnchor, constant: -2),
            textHeightConstraint,

            placeholderLabel.leadingAnchor.constraint(equalTo: textView.leadingAnchor, constant: 10),
            placeholderLabel.centerYAnchor.constraint(equalTo: pillView.topAnchor, constant: 19),
            placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: emojiButton.leadingAnchor, constant: -4),

            counterLabel.trailingAnchor.constraint(equalTo: emojiButton.leadingAnchor, constant: -2),
            counterLabel.bottomAnchor.constraint(equalTo: pillView.bottomAnchor, constant: -10),

            emojiButton.trailingAnchor.constraint(equalTo: pillView.trailingAnchor, constant: -2),
            emojiButton.bottomAnchor.constraint(equalTo: pillView.bottomAnchor, constant: -1),
            emojiButton.widthAnchor.constraint(equalToConstant: 36),
            emojiButton.heightAnchor.constraint(equalToConstant: 36),

            actionButton.trailingAnchor.constraint(equalTo: inputRow.trailingAnchor),
            actionButton.bottomAnchor.constraint(equalTo: inputRow.bottomAnchor, constant: -1),
            actionButton.widthAnchor.constraint(equalToConstant: 36),
            actionButton.heightAnchor.constraint(equalToConstant: 36),
        ])
    }

    // MARK: - Visual Updates

    private func applyTheme(_ newTheme: NativeComposerTheme) {
        theme = newTheme
        blurView.effect = UIBlurEffect(style: newTheme.isDark ? .systemChromeMaterialDark : .systemChromeMaterialLight)
        tintOverlay.backgroundColor = newTheme.surface.withAlphaComponent(newTheme.isDark ? 0.72 : 0.82)
        topDivider.backgroundColor = newTheme.divider
        bannerStripe.backgroundColor = newTheme.accent
        bannerTitleLabel.textColor = newTheme.accent
        bannerBodyLabel.textColor = newTheme.secondaryText
        bannerCloseButton.tintColor = newTheme.secondaryText
        attachButton.tintColor = newTheme.secondaryText
        pillView.backgroundColor = newTheme.fieldBg
        pillView.layer.borderColor = newTheme.divider.withAlphaComponent(0.6).cgColor
        textView.textColor = newTheme.text
        textView.tintColor = newTheme.accent
        textView.keyboardAppearance = newTheme.isDark ? .dark : .light
        placeholderLabel.textColor = newTheme.secondaryText
        emojiButton.tintColor = emojiOpen ? newTheme.accent : newTheme.secondaryText
        counterLabel.textColor = overLimit ? newTheme.danger : newTheme.secondaryText
        updateActionButton(animated: false)
    }

    private func updateBottomPadding() {
        let bottomInset = keyboardVisible ? 0 : safeAreaInsets.bottom
        rootBottomConstraint.constant = -(8 + bottomInset)
    }

    private func updatePlaceholder() {
        placeholderLabel.isHidden = textView.hasText || textView.markedTextRange != nil
    }

    private func updateTextHeight() {
        let width = textView.bounds.width
        guard width > 0 else { return }
        let fitting = textView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let clamped = min(max(fitting, minTextHeight), maxTextHeight)
        let shouldScroll = fitting > maxTextHeight + 1
        if textView.isScrollEnabled != shouldScroll {
            textView.isScrollEnabled = shouldScroll
        }
        if abs(textHeightConstraint.constant - clamped) >= 0.5 {
            textHeightConstraint.constant = clamped
            invalidateIntrinsicContentSize()
            superview?.layoutIfNeeded()
        }
    }

    private var hasPayload: Bool {
        let trimmed = (textView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty || mode == "forward" || mode == "edit"
    }

    private func updateActionButton(animated: Bool) {
        let shouldShowSend = hasPayload
        let effectiveEnabled = mode == "edit" ? canEdit : canSend
        let symbolName: String
        let label: String
        if shouldShowSend {
            symbolName = mode == "edit" ? "checkmark" : "arrow.up"
            label = mode == "edit" ? "保存" : "发送"
        } else {
            symbolName = "mic"
            label = "语音消息"
        }

        let symbolConfig = UIImage.SymbolConfiguration(pointSize: shouldShowSend ? 17 : 21, weight: .semibold)
        let image = UIImage(systemName: symbolName, withConfiguration: symbolConfig)
        actionButton.accessibilityLabel = label
        actionButton.isEnabled = shouldShowSend ? (effectiveEnabled && !overLimit) : canSend
        actionButton.alpha = actionButton.isEnabled ? 1.0 : 0.45

        let applyStyle = {
            self.actionButton.setImage(image, for: .normal)
            if shouldShowSend {
                self.actionButton.backgroundColor = self.theme.accent
                self.actionButton.tintColor = .white
            } else {
                self.actionButton.backgroundColor = .clear
                self.actionButton.tintColor = self.theme.secondaryText
            }
        }

        if animated && shouldShowSend != showingSendIcon {
            showingSendIcon = shouldShowSend
            UIView.animate(withDuration: 0.14, animations: {
                self.actionButton.transform = CGAffineTransform(scaleX: 0.72, y: 0.72)
            }, completion: { _ in
                applyStyle()
                UIView.animate(
                    withDuration: 0.24,
                    delay: 0,
                    usingSpringWithDamping: 0.65,
                    initialSpringVelocity: 0.8,
                    options: [.allowUserInteraction],
                    animations: { self.actionButton.transform = .identity }
                )
            })
        } else {
            showingSendIcon = shouldShowSend
            applyStyle()
        }
    }

    // MARK: - Actions

    @objc private func handleAttachTap() {
        lightHaptic.impactOccurred()
        blurInput()
        onAction?("attach")
    }

    @objc private func handleEmojiTap() {
        lightHaptic.impactOccurred()
        if emojiOpen {
            onAction?("toggleEmoji")
            focusInput()
        } else {
            blurInput()
            onAction?("toggleEmoji")
        }
    }

    @objc private func handleActionTap() {
        lightHaptic.impactOccurred()
        if hasPayload {
            onSend?(textView.text ?? "")
        } else {
            blurInput()
            onAction?("voice")
        }
    }

    @objc private func handleActionLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, hasPayload, mode != "edit", canSend, !overLimit else { return }
        mediumHaptic.impactOccurred()
        onAction?("sendMenu")
    }

    @objc private func handleBannerTap() {
        onAction?("barTap")
    }

    @objc private func handleBannerClose() {
        lightHaptic.impactOccurred()
        onAction?("barCancel")
    }
}

extension EchoNativeComposerBar: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        updatePlaceholder()
        updateTextHeight()
        updateActionButton(animated: true)
        guard !isApplyingExternalUpdate else { return }
        let range = textView.selectedRange
        onTextChange?(textView.text ?? "", range.location, range.location + range.length)
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard !isApplyingExternalUpdate else { return }
        let range = textView.selectedRange
        onTextChange?(textView.text ?? "", range.location, range.location + range.length)
    }
}

extension UIColor {
    convenience init?(hex: String?) {
        guard let raw = hex?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.hasPrefix("#") else { return nil }
        let stripped = String(raw.dropFirst())
        guard stripped.count == 6, let value = UInt64(stripped, radix: 16) else { return nil }
        let r = CGFloat((value >> 16) & 0xff) / 255.0
        let g = CGFloat((value >> 8) & 0xff) / 255.0
        let b = CGFloat(value & 0xff) / 255.0
        self.init(red: r, green: g, blue: b, alpha: 1.0)
    }
}
