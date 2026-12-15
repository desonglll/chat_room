import SwiftUI

struct CachedAsyncImage<Content: View, Placeholder: View>: View {
    let url: URL?
    var fallbackURL: URL? = nil
    var maxPixelSize: Int? = nil
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var loaded: UIImage?
    @State private var failed = false

    private var resolvedImage: UIImage? {
        if let loaded { return loaded }
        if let url, let hit = MediaCache.shared.cachedImage(for: url, maxPixelSize: maxPixelSize) { return hit }
        if let fallbackURL, let hit = MediaCache.shared.cachedImage(for: fallbackURL, maxPixelSize: maxPixelSize) { return hit }
        return nil
    }

    var body: some View {
        ZStack {
            if let img = resolvedImage {
                content(Image(uiImage: img))
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url else {
                failed = true
                return
            }
            if let hit = MediaCache.shared.cachedImage(for: url, maxPixelSize: maxPixelSize) {
                loaded = hit
                return
            }
            if let fetched = await MediaCache.shared.image(for: url, maxPixelSize: maxPixelSize) {
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) { loaded = fetched }
                return
            }
            if let fallbackURL, fallbackURL != url,
               let fallback = await MediaCache.shared.image(for: fallbackURL, maxPixelSize: maxPixelSize) {
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) { loaded = fallback }
                return
            }
            failed = true
        }
    }
}
