import Capacitor
import UIKit
import WebKit

/// Production bridge controller for Echo Chat on iOS:
/// - Registers `EchoNativePlugin`
/// - Enables inline media playback & non-gesture continuation for voice/video notes
/// - Disables outer WKWebView scroll bounce so inner message list scrolling feels native
/// - Applies a native blur curtain in the app switcher when privacy screen is enabled
final class EchoViewController: CAPBridgeViewController {
    var privacyScreenEnabled = false
    private var privacyBlurView: UIVisualEffectView?

    override func capacitorDidLoad() {
        super.capacitorDidLoad()
        bridge?.registerPluginInstance(EchoNativePlugin())
        configureWebViewSurface()
        observePrivacyLifecycle()
    }

    override func webViewConfiguration(for instanceConfiguration: InstanceConfiguration) -> WKWebViewConfiguration {
        let config = super.webViewConfiguration(for: instanceConfiguration)
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = true
        return config
    }

    private func configureWebViewSurface() {
        guard let scrollView = webView?.scrollView else { return }
        scrollView.bounces = false
        scrollView.alwaysBounceVertical = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.contentInsetAdjustmentBehavior = .never
    }

    private func observePrivacyLifecycle() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWillResignActive),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    @objc private func handleWillResignActive() {
        guard privacyScreenEnabled, privacyBlurView == nil else { return }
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
