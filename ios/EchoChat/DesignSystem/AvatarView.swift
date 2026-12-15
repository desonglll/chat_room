import SwiftUI

struct AvatarView: View {
    let title: String
    let avatarEmoji: String
    var seed: String = ""
    var size: CGFloat = 48
    var isOnline: Bool = false

    private var initials: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "?" }
        let words = trimmed.split(separator: " ")
        if words.count >= 2, let a = words[0].first, let b = words[1].first {
            return String([a, b]).uppercased()
        }
        return String(trimmed.prefix(2)).uppercased()
    }

    private var isImagePath: Bool {
        avatarEmoji.hasPrefix("/api/") || avatarEmoji.hasPrefix("http://") || avatarEmoji.hasPrefix("https://")
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if isImagePath, let url = EchoConfig.resolveURL(avatarEmoji) {
                    CachedAsyncImage(url: url, maxPixelSize: Int(size * 3)) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        fallbackCircle
                    }
                    .frame(width: size, height: size)
                    .clipShape(Circle())
                } else {
                    fallbackCircle
                }
            }

            if isOnline {
                Circle()
                    .fill(Color.green)
                    .frame(width: max(10, size * 0.24), height: max(10, size * 0.24))
                    .overlay(Circle().stroke(Color(UIColor.systemBackground), lineWidth: 2))
                    .offset(x: 1, y: 1)
            }
        }
    }

    private var fallbackCircle: some View {
        Circle()
            .fill(EchoColors.avatarGradient(for: seed.isEmpty ? title : seed))
            .frame(width: size, height: size)
            .overlay {
                if !avatarEmoji.isEmpty && !isImagePath {
                    Text(avatarEmoji)
                        .font(.system(size: size * 0.48))
                } else {
                    Text(initials)
                        .font(.system(size: size * 0.36, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
    }
}
