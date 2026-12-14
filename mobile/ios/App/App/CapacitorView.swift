import SwiftUI
import UIKit

public struct CapacitorView: UIViewControllerRepresentable {
    public func makeUIViewController(context: Context) -> UIViewController {
        EchoRootViewController()
    }

    public func updateUIViewController(_ vc: UIViewController, context: Context) {}
}
