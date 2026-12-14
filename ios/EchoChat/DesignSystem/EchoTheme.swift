import SwiftUI
import UIKit

enum EchoAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色模式"
        case .dark: "深色模式"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum EchoAccent: String, CaseIterable, Identifiable {
    case telegramBlue
    case emerald
    case coral
    case violet
    case indigo

    var id: String { rawValue }

    var label: String {
        switch self {
        case .telegramBlue: "经典蓝"
        case .emerald: "翡翠绿"
        case .coral: "珊瑚橙"
        case .violet: "紫罗兰"
        case .indigo: "深靛蓝"
        }
    }

    var color: Color {
        switch self {
        case .telegramBlue: Color(red: 0.0, green: 0.478, blue: 1.0)
        case .emerald: Color(red: 0.145, green: 0.725, blue: 0.451)
        case .coral: Color(red: 0.96, green: 0.42, blue: 0.28)
        case .violet: Color(red: 0.54, green: 0.36, blue: 0.96)
        case .indigo: Color(red: 0.34, green: 0.33, blue: 0.84)
        }
    }
}

enum EchoColors {
    static let chatCanvas = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.06, green: 0.07, blue: 0.09, alpha: 1)
            : UIColor(red: 0.925, green: 0.945, blue: 0.965, alpha: 1)
    })

    static let incomingBubble = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.145, green: 0.155, blue: 0.185, alpha: 1)
            : UIColor.white
    })

    static let outgoingBubble = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.16, green: 0.34, blue: 0.56, alpha: 1)
            : UIColor(red: 0.878, green: 0.955, blue: 0.855, alpha: 1)
    })

    static let outgoingText = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? .white : UIColor(red: 0.08, green: 0.10, blue: 0.12, alpha: 1)
    })

    static let outgoingMeta = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 1, alpha: 0.65)
            : UIColor(red: 0.25, green: 0.52, blue: 0.28, alpha: 0.85)
    })

    static let incomingMeta = Color(UIColor.secondaryLabel)

    static let servicePill = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 0.18, alpha: 0.82)
            : UIColor(red: 0.36, green: 0.44, blue: 0.52, alpha: 0.42)
    })

    static let avatarGradients: [[Color]] = [
        [Color(red: 0.99, green: 0.47, blue: 0.42), Color(red: 0.91, green: 0.27, blue: 0.35)],
        [Color(red: 1.0, green: 0.67, blue: 0.27), Color(red: 0.95, green: 0.46, blue: 0.22)],
        [Color(red: 0.67, green: 0.48, blue: 0.98), Color(red: 0.45, green: 0.34, blue: 0.94)],
        [Color(red: 0.33, green: 0.82, blue: 0.46), Color(red: 0.16, green: 0.68, blue: 0.40)],
        [Color(red: 0.25, green: 0.77, blue: 0.89), Color(red: 0.16, green: 0.58, blue: 0.89)],
        [Color(red: 0.35, green: 0.66, blue: 1.0), Color(red: 0.19, green: 0.47, blue: 0.96)],
        [Color(red: 0.98, green: 0.44, blue: 0.72), Color(red: 0.87, green: 0.27, blue: 0.56)],
    ]

    static func avatarGradient(for seed: String) -> LinearGradient {
        let hash = seed.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        let pair = avatarGradients[abs(hash) % avatarGradients.count]
        return LinearGradient(colors: pair, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func senderColor(for seed: String) -> Color {
        let hash = seed.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        return avatarGradients[abs(hash) % avatarGradients.count][1]
    }
}

/// Authentic Telegram-style rounded message bubble shape with optional subtle bottom corner tail.
struct BubbleShape: Shape {
    let isOutgoing: Bool
    let showTail: Bool

    func path(in rect: CGRect) -> Path {
        let r: CGFloat = 17
        let small: CGFloat = showTail ? 5 : 17
        let tl = r
        let tr = r
        let bl = isOutgoing ? r : small
        let br = isOutgoing ? small : r
        return UnevenRoundedRectangle(
            topLeadingRadius: tl,
            bottomLeadingRadius: bl,
            bottomTrailingRadius: br,
            topTrailingRadius: tr,
            style: .continuous
        ).path(in: rect)
    }
}
