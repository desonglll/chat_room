import SwiftUI

struct CachedAsyncImage<Content: View, Placeholder: View>: View {
    let url: URL?
    var fallbackURL: URL? = nil
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var loaded: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let img = loaded ?? url.flatMap({ MediaCache.shared.cachedImage(for: $0) }) {
                content(Image(uiImage: img))
            } else if failed {
                placeholder()
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url else {
                failed = true
                return
            }
            if let hit = MediaCache.shared.cachedImage(for: url) {
                loaded = hit
                return
            }
            if let fetched = await MediaCache.shared.image(for: url) {
                loaded = fetched
                return
            }
            if let fallbackURL, fallbackURL != url, let fallback = await MediaCache.shared.image(for: fallbackURL) {
                loaded = fallback
                return
            }
            failed = true
        }
    }
}
