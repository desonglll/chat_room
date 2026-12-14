import Observation
import SwiftUI
import UIKit

/// Observes UIKit keyboard frame notifications with exact curve duration so the chat
/// timeline stays locked 1:1 with the keyboard and never flashes the scroll-to-bottom FAB.
@Observable
final class KeyboardSyncObserver {
    var currentHeight: CGFloat = 0
    var lastKeyboardHeight: CGFloat = 310
    var animationDuration: Double = 0.25
    var isTransitioning: Bool = false

    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
    private var settleTask: Task<Void, Never>?

    init() {
        let nc = NotificationCenter.default
        let willChange = nc.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self else { return }
            let endFrame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .zero
            let duration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
            let screenHeight = UIScreen.main.bounds.height
            let overlap = max(0, screenHeight - endFrame.origin.y)
            MainActor.assumeIsolated {
                self.animationDuration = duration > 0 ? duration : 0.25
                self.isTransitioning = true
                self.currentHeight = overlap
                if overlap > 180 {
                    self.lastKeyboardHeight = overlap
                }
                self.settleTask?.cancel()
                self.settleTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(Int((duration + 0.08) * 1000)))
                    if !Task.isCancelled {
                        self?.isTransitioning = false
                    }
                }
            }
        }
        observers.append(willChange)
    }

    deinit {
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
    }
}
