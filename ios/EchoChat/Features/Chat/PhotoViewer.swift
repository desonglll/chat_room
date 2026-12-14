import SwiftUI
import UIKit

struct PhotoViewerItem: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    var caption: String = ""
    let previewURL: URL?
    let originalURL: URL
    let fileName: String
}

/// Full-screen native iOS multi-photo gallery viewer with:
/// - Swipeable page gallery across all photos in the conversation
/// - True UIKit UIScrollView 120Hz pinch zoom + double-tap zoom
/// - Zoom-aware velocity vertical drag-to-dismiss with dynamic scale shrink & corner radius
/// - Native Save to Photos + UIActivityViewController share sheet
struct PhotoViewer: View {
    let items: [PhotoViewerItem]
    @Environment(\.dismiss) private var dismiss

    @State private var currentIndex: Int
    @State private var isZoomedIn = false
    @State private var isSaving = false
    @State private var showChrome = true
    @State private var dragOffset: CGFloat = 0
    @State private var shareFileURL: URL?
    @State private var toastText: String?

    init(item: PhotoViewerItem) {
        self.items = [item]
        self._currentIndex = State(initialValue: 0)
    }

    init(items: [PhotoViewerItem], initialIndex: Int) {
        self.items = items
        let safeIdx = max(0, min(items.count - 1, initialIndex))
        self._currentIndex = State(initialValue: safeIdx)
    }

    private var currentItem: PhotoViewerItem {
        items[max(0, min(items.count - 1, currentIndex))]
    }

    private var dragProgress: CGFloat {
        min(1, abs(dragOffset) / 260)
    }

    private var backdropOpacity: Double {
        max(0.12, 1.0 - Double(dragProgress) * 0.88)
    }

    var body: some View {
        ZStack {
            Color.black
                .opacity(backdropOpacity)
                .ignoresSafeArea()

            TabView(selection: $currentIndex) {
                ForEach(Array(items.enumerated()), id: \.element.id) { idx, photo in
                    GalleryPhotoPage(
                        item: photo,
                        onZoomStateChanged: { zoomed in
                            if idx == currentIndex { isZoomedIn = zoomed }
                        },
                        onSingleTap: {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                showChrome.toggle()
                            }
                        }
                    )
                    .tag(idx)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            .clipShape(RoundedRectangle(cornerRadius: dragProgress * 24, style: .continuous))
            .scaleEffect(1.0 - dragProgress * 0.14)
            .offset(y: dragOffset)
            .simultaneousGesture(
                DragGesture(minimumDistance: 16)
                    .onChanged { value in
                        guard !isZoomedIn else { return }
                        if abs(value.translation.height) > abs(value.translation.width) * 1.25 {
                            dragOffset = value.translation.height
                        }
                    }
                    .onEnded { value in
                        guard !isZoomedIn, dragOffset != 0 else { return }
                        let projected = abs(value.predictedEndTranslation.height)
                        if abs(value.translation.height) > 100 || projected > 240 {
                            Haptics.light()
                            dismiss()
                        } else {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                dragOffset = 0
                            }
                        }
                    }
            )
            .onChange(of: currentIndex) { _, _ in
                isZoomedIn = false
                Haptics.selection()
            }

            if showChrome {
                VStack {
                    topBar
                    Spacer()

                    if let toastText {
                        Text(toastText)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(.bottom, 12)
                            .transition(.opacity)
                    }

                    if !currentItem.caption.isEmpty {
                        HStack {
                            Text(currentItem.caption)
                                .font(.subheadline)
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 12)
                        .padding(.bottom, 18)
                        .background(
                            LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .top, endPoint: .bottom)
                                .ignoresSafeArea(edges: .bottom)
                        )
                    }
                }
                .transition(.opacity)
            }
        }
        .statusBarHidden(!showChrome)
        .sheet(item: Binding(
            get: { shareFileURL.map { ShareFileWrapper(url: $0) } },
            set: { if $0 == nil { shareFileURL = nil } }
        )) { wrapper in
            ActivityShareSheet(items: [wrapper.url])
                .ignoresSafeArea()
        }
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            Button {
                Haptics.light()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(TactilePressButtonStyle(scale: 0.9))
            .accessibilityLabel("关闭预览")

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(currentItem.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if items.count > 1 {
                        Text("\(currentIndex + 1) / \(items.count)")
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
                if !currentItem.subtitle.isEmpty {
                    Text(currentItem.subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                }
            }

            Spacer()

            Button {
                Task { await saveToPhotos() }
            } label: {
                Group {
                    if isSaving {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "square.and.arrow.down")
                            .font(.body.weight(.semibold))
                    }
                }
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(TactilePressButtonStyle(scale: 0.9))
            .disabled(isSaving)
            .accessibilityLabel("保存到相册")

            Button {
                Task { await sharePhoto() }
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(TactilePressButtonStyle(scale: 0.9))
            .accessibilityLabel("分享图片")
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(
            LinearGradient(colors: [.black.opacity(0.65), .clear], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .top)
        )
    }

    private func saveToPhotos() async {
        let item = currentItem
        isSaving = true
        defer { isSaving = false }
        do {
            try await MediaCache.shared.saveToPhotos(url: item.originalURL, fileName: item.fileName, isVideo: false)
            Haptics.success()
            showLocalToast("已保存到系统相册")
        } catch {
            Haptics.error()
            showLocalToast(error.localizedDescription)
        }
    }

    private func sharePhoto() async {
        let item = currentItem
        do {
            let local = try await MediaCache.shared.downloadFile(from: item.originalURL, fileName: item.fileName)
            shareFileURL = local
        } catch {
            Haptics.error()
            showLocalToast(error.localizedDescription)
        }
    }

    private func showLocalToast(_ text: String) {
        withAnimation { toastText = text }
        Task {
            try? await Task.sleep(for: .seconds(2.0))
            withAnimation { toastText = nil }
        }
    }
}

private struct GalleryPhotoPage: View {
    let item: PhotoViewerItem
    let onZoomStateChanged: (Bool) -> Void
    let onSingleTap: () -> Void

    @State private var fullImage: UIImage?
    @State private var isLoading = true

    var body: some View {
        Group {
            if let img = fullImage {
                ZoomableImageScrollView(
                    image: img,
                    onZoomStateChanged: onZoomStateChanged,
                    onSingleTap: onSingleTap
                )
            } else if isLoading {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(1.2)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.system(size: 40))
                        .foregroundStyle(.white.opacity(0.75))
                    Text("无法加载图片")
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .task(id: item.originalURL) {
            if let preview = item.previewURL, let cached = MediaCache.shared.cachedImage(for: preview) {
                fullImage = cached
            }
            if let origCached = MediaCache.shared.cachedImage(for: item.originalURL) {
                fullImage = origCached
                isLoading = false
                return
            }
            if let loaded = await MediaCache.shared.image(for: item.originalURL) {
                fullImage = loaded
            } else if let preview = item.previewURL, let loaded = await MediaCache.shared.image(for: preview) {
                fullImage = loaded
            }
            isLoading = false
        }
    }
}

private struct ShareFileWrapper: Identifiable {
    let id = UUID()
    let url: URL
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// True UIKit UIScrollView container giving native 120Hz ProMotion pinch zoom + double-tap zoom.
private struct ZoomableImageScrollView: UIViewRepresentable {
    let image: UIImage
    let onZoomStateChanged: (Bool) -> Void
    let onSingleTap: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onZoomStateChanged: onZoomStateChanged, onSingleTap: onSingleTap)
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.backgroundColor = .clear
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 1.0
        scroll.maximumZoomScale = 4.0
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.bouncesZoom = true
        scroll.contentInsetAdjustmentBehavior = .never

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(imageView)

        NSLayoutConstraint.activate([
            imageView.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            imageView.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            imageView.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
        ])

        context.coordinator.imageView = imageView
        context.coordinator.scrollView = scroll

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        scroll.addGestureRecognizer(singleTap)

        return scroll
    }

    func updateUIView(_ uiView: UIScrollView, context: Context) {
        context.coordinator.imageView?.image = image
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let onZoomStateChanged: (Bool) -> Void
        let onSingleTap: () -> Void
        weak var imageView: UIImageView?
        weak var scrollView: UIScrollView?

        init(onZoomStateChanged: @escaping (Bool) -> Void, onSingleTap: @escaping () -> Void) {
            self.onZoomStateChanged = onZoomStateChanged
            self.onSingleTap = onSingleTap
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            onZoomStateChanged(scrollView.zoomScale > 1.05)
        }

        @objc func handleSingleTap() {
            onSingleTap()
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scroll = scrollView, let imageView else { return }
            if scroll.zoomScale > 1.05 {
                scroll.setZoomScale(1.0, animated: true)
            } else {
                let point = gesture.location(in: imageView)
                let size = CGSize(width: scroll.bounds.width / 2.5, height: scroll.bounds.height / 2.5)
                let origin = CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
                scroll.zoom(to: CGRect(origin: origin, size: size), animated: true)
            }
        }
    }
}
