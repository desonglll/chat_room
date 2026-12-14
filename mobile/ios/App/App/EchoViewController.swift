import Capacitor
import UIKit
import WebKit

/// Production bridge controller for Echo Chat on iOS:
/// - Registers `EchoNativePlugin` and keeps a weak reference to `EchoRootViewController`
/// - Enables inline media playback & non-gesture continuation for voice/video notes
/// - Disables outer WKWebView scroll bounce and clamps WebKit's unwanted keyboard scroll offset
final class EchoViewController: CAPBridgeViewController {
    var privacyScreenEnabled = false
    weak var rootHost: EchoRootViewController?
    private(set) var nativePlugin: EchoNativePlugin?

    override func capacitorDidLoad() {
        super.capacitorDidLoad()
        let plugin = EchoNativePlugin()
        nativePlugin = plugin
        bridge?.registerPluginInstance(plugin)
        configureWebViewSurface()
    }

    override func webViewConfiguration(for instanceConfiguration: InstanceConfiguration) -> WKWebViewConfiguration {
        let config = super.webViewConfiguration(for: instanceConfiguration)
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = true
        return config
    }

    func resetWebScrollOffsetIfNeeded() {
        guard let scrollView = webView?.scrollView else { return }
        if scrollView.contentOffset != .zero {
            scrollView.setContentOffset(.zero, animated: false)
        }
    }

    private func configureWebViewSurface() {
        guard let scrollView = webView?.scrollView else { return }
        scrollView.bounces = false
        scrollView.alwaysBounceVertical = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delegate = self
    }
}

extension EchoViewController: UIScrollViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView.contentOffset != .zero {
            scrollView.contentOffset = .zero
        }
    }
}
