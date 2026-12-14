import Capacitor
import UIKit

/// Root native host controller on iOS that embeds Capacitor's `EchoViewController`
/// above a frame-synchronized Telegram-parity `EchoNativeComposerBar`.
///
/// Layout invariants:
/// - When `composerBar` is visible (active chat):
///   `bridgeVC.view.bottom == composerBar.top`, and `composerBar.bottom == view.bottom - keyboardOverlap`.
/// - When `composerBar` is hidden (Login, ChatList, Settings, Modals):
///   `bridgeVC.view.bottom == view.bottom - keyboardOverlap` so Web inputs never hide under the keyboard.
@MainActor
final class EchoRootViewController: UIViewController {
    let bridgeVC = EchoViewController()
    let composerBar = EchoNativeComposerBar()

    private var composerVisible = false
    private var keyboardOverlap: CGFloat = 0
    private var privacyBlurView: UIVisualEffectView?

    private var webBottomToComposer: NSLayoutConstraint!
    private var webBottomToKeyboard: NSLayoutConstraint!
    private var composerBottomToView: NSLayoutConstraint!

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(hex: "#181818") ?? .black
        bridgeVC.rootHost = self

        addChild(bridgeVC)
        bridgeVC.view.translatesAutoresizingMaskIntoConstraints = false
        composerBar.translatesAutoresizingMaskIntoConstraints = false
        composerBar.isHidden = true

        view.addSubview(bridgeVC.view)
        view.addSubview(composerBar)
        bridgeVC.didMove(toParent: self)

        webBottomToComposer = bridgeVC.view.bottomAnchor.constraint(equalTo: composerBar.topAnchor)
        webBottomToKeyboard = bridgeVC.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        composerBottomToView = composerBar.bottomAnchor.constraint(equalTo: view.bottomAnchor)

        NSLayoutConstraint.activate([
            bridgeVC.view.topAnchor.constraint(equalTo: view.topAnchor),
            bridgeVC.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bridgeVC.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webBottomToKeyboard,

            composerBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            composerBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            composerBottomToView,
        ])

        wireComposerCallbacks()
        installDismissGesture()
        observeKeyboardAndLifecycle()
    }

    override var childForStatusBarStyle: UIViewController? { bridgeVC }
    override var childForStatusBarHidden: UIViewController? { bridgeVC }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        bridgeVC.supportedInterfaceOrientations
    }

    func configureComposer(_ config: NativeComposerConfig) {
        if let theme = config.theme {
            view.backgroundColor = theme.bg
        }
        composerBar.apply(config: config)
        setComposerVisible(config.visible)
    }

    func setComposerText(_ text: String, selectionStart: Int?, selectionEnd: Int?) {
        composerBar.setText(text, selectionStart: selectionStart, selectionEnd: selectionEnd)
    }

    func focusComposer() {
        guard composerVisible else { return }
        composerBar.focusInput()
    }

    func blurComposer() {
        composerBar.blurInput()
    }

    // MARK: - Private Wiring

    private func setComposerVisible(_ visible: Bool) {
        guard composerVisible != visible else {
            emitMetrics()
            return
        }
        composerVisible = visible
        if !visible {
            composerBar.blurInput()
        }
        composerBar.isHidden = !visible
        webBottomToComposer.isActive = visible
        webBottomToKeyboard.isActive = !visible
        view.layoutIfNeeded()
        emitMetrics()
    }

    private func wireComposerCallbacks() {
        composerBar.onTextChange = { [weak self] text, start, end in
            self?.bridgeVC.nativePlugin?.emitComposerTextChange(text: text, selectionStart: start, selectionEnd: end)
        }
        composerBar.onSend = { [weak self] text in
            self?.bridgeVC.nativePlugin?.emitComposerSend(text: text)
        }
        composerBar.onAction = { [weak self] action in
            self?.bridgeVC.nativePlugin?.emitComposerAction(action: action)
        }
        composerBar.onHeightChange = { [weak self] in
            self?.emitMetrics()
        }
    }

    private func installDismissGesture() {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleComposerPan(_:)))
        pan.cancelsTouchesInView = false
        composerBar.addGestureRecognizer(pan)
    }

    @objc private func handleComposerPan(_ gesture: UIPanGestureRecognizer) {
        guard keyboardOverlap > 0 else { return }
        let translation = gesture.translation(in: view)
        let velocity = gesture.velocity(in: view)
        if gesture.state == .ended && (translation.y > 44 || velocity.y > 420) {
            composerBar.blurInput()
        }
    }

    private func observeKeyboardAndLifecycle() {
        let nc = NotificationCenter.default
        nc.addObserver(
            self,
            selector: #selector(handleKeyboardWillChangeFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleKeyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleWillResignActive),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    @objc private func handleKeyboardWillChangeFrame(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let endFrameScreen = userInfo[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else {
            return
        }
        let endFrame = view.convert(endFrameScreen, from: nil)
        let overlap = max(0, view.bounds.maxY - endFrame.minY)
        applyKeyboardOverlap(overlap, userInfo: userInfo)
    }

    @objc private func handleKeyboardWillHide(_ notification: Notification) {
        applyKeyboardOverlap(0, userInfo: notification.userInfo)
    }

    private func applyKeyboardOverlap(_ overlap: CGFloat, userInfo: [AnyHashable: Any]?) {
        let rounded = overlap.rounded()
        let duration = (userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        let curveRaw = (userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt) ?? 7
        let options = UIView.AnimationOptions(rawValue: (curveRaw << 16) | UIView.AnimationOptions.beginFromCurrentState.rawValue)

        keyboardOverlap = rounded
        composerBottomToView.constant = -rounded
        webBottomToKeyboard.constant = -rounded
        composerBar.setKeyboardVisible(rounded > 0)

        UIView.animate(withDuration: duration, delay: 0, options: options) {
            self.view.layoutIfNeeded()
        }
        bridgeVC.resetWebScrollOffsetIfNeeded()
        emitMetrics()
    }

    private func emitMetrics() {
        let composerHeight = composerVisible ? composerBar.bounds.height : 0
        bridgeVC.nativePlugin?.emitComposerHeightChange(
            height: Int(composerHeight.rounded()),
            keyboardHeight: Int(keyboardOverlap.rounded()),
            keyboardOpen: keyboardOverlap > 0
        )
    }

    @objc private func handleWillResignActive() {
        guard bridgeVC.privacyScreenEnabled, privacyBlurView == nil else { return }
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
        blur.frame = view.bounds
        blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(blur)
        privacyBlurView = blur
    }

    @objc private func handleDidBecomeActive() {
        privacyBlurView?.removeFromSuperview()
        privacyBlurView = nil
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }
}
