import CryptoKit
import Foundation
import ImageIO
import Photos
import UIKit

/// Strips `Authorization` across cross-host HTTP redirects (API -> Aliyun OSS presigned URLs)
/// so OSS never returns `InvalidArgument: Only one auth mechanism allowed`.
private nonisolated final class RedirectAuthStripper: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var next = request
        if response.url?.host != request.url?.host {
            next.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        completionHandler(next)
    }
}

/// High-performance two-tier native media cache (NSCache in-memory + persistent Caches/ disk).
/// All disk I/O, ImageIO downsampling, and `preparingForDisplay()` decoding execute strictly
/// off the MainActor so 120Hz ProMotion scrolling never stalls on image decompression.
nonisolated final class MediaCache: @unchecked Sendable {
    static let shared = MediaCache()

    private let memory = NSCache<NSString, UIImage>()
    private let diskDir: URL
    private let downloadSession: URLSession
    private let inFlightLock = NSLock()
    private var inFlightTasks: [String: Task<UIImage?, Never>] = [:]

    private init() {
        memory.countLimit = 260
        memory.totalCostLimit = 96 * 1024 * 1024
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        diskDir = caches.appendingPathComponent("EchoMediaCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 180
        config.urlCache = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 256 * 1024 * 1024)
        downloadSession = URLSession(configuration: config, delegate: RedirectAuthStripper(), delegateQueue: nil)
    }

    func cachedImage(for url: URL, maxPixelSize: Int? = nil) -> UIImage? {
        memory.object(forKey: cacheKey(for: url, maxPixelSize: maxPixelSize))
    }

    func image(for url: URL, maxPixelSize: Int? = nil) async -> UIImage? {
        let keyString = cacheKeyString(for: url, maxPixelSize: maxPixelSize)
        if let hit = memory.object(forKey: keyString as NSString) {
            return hit
        }

        let task: Task<UIImage?, Never> = inFlightLock.withLock {
            if let existing = inFlightTasks[keyString] {
                return existing
            }
            let created = Task.detached(priority: .userInitiated) { [self] () -> UIImage? in
                defer {
                    _ = self.inFlightLock.withLock {
                        self.inFlightTasks.removeValue(forKey: keyString)
                    }
                }
                let path = self.diskPath(for: url)
                if let data = try? Data(contentsOf: path, options: .mappedIfSafe),
                   let decoded = Self.decodeAndPrepare(data: data, maxPixelSize: maxPixelSize) {
                    let cost = Self.imageCost(decoded)
                    self.memory.setObject(decoded, forKey: keyString as NSString, cost: cost)
                    return decoded
                }
                do {
                    let (data, response) = try await self.downloadSession.data(from: url)
                    guard let http = response as? HTTPURLResponse,
                          (200...299).contains(http.statusCode),
                          let decoded = Self.decodeAndPrepare(data: data, maxPixelSize: maxPixelSize) else {
                        return nil
                    }
                    let cost = Self.imageCost(decoded)
                    self.memory.setObject(decoded, forKey: keyString as NSString, cost: cost)
                    try? data.write(to: path, options: .atomic)
                    return decoded
                } catch {
                    return nil
                }
            }
            inFlightTasks[keyString] = created
            return created
        }

        return await task.value
    }

    /// Downsamples via ImageIO (never expanding full 12MP pixels into RAM) and pre-decodes
    /// off the main thread so UIKit/SwiftUI renders in a single GPU texture upload.
    private static func decodeAndPrepare(data: Data, maxPixelSize: Int?) -> UIImage? {
        if let maxPx = maxPixelSize, maxPx > 0 {
            let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
            if let src = CGImageSourceCreateWithData(data as CFData, sourceOpts as CFDictionary) {
                let thumbOpts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPx,
                ]
                if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) {
                    let img = UIImage(cgImage: cg)
                    return img.preparingForDisplay() ?? img
                }
            }
        }
        guard let img = UIImage(data: data) else { return nil }
        return img.preparingForDisplay() ?? img
    }

    private static func imageCost(_ image: UIImage) -> Int {
        guard let cg = image.cgImage else { return 64 * 1024 }
        return cg.bytesPerRow * cg.height
    }

    private func cacheKeyString(for url: URL, maxPixelSize: Int?) -> String {
        if let maxPixelSize, maxPixelSize > 0 {
            return "\(url.absoluteString)#px\(maxPixelSize)"
        }
        return url.absoluteString
    }

    private func cacheKey(for url: URL, maxPixelSize: Int?) -> NSString {
        cacheKeyString(for: url, maxPixelSize: maxPixelSize) as NSString
    }

    func downloadFile(from url: URL, fileName: String) async throws -> URL {
        let (tempURL, response) = try await downloadSession.download(from: url)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw APIError.httpStatus(http.statusCode, "下载失败 (\(http.statusCode))")
        }
        let cleanName = (fileName as NSString).lastPathComponent.replacingOccurrences(of: "/", with: "_")
        let safeName = cleanName.isEmpty ? "attachment" : cleanName
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("echo-downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent("\(UUID().uuidString)-\(safeName)")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tempURL, to: dest)
        return dest
    }

    func saveToPhotos(url: URL, fileName: String, isVideo: Bool) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw APIError.httpStatus(403, "请先在系统设置中允许访问相册")
        }
        let localFile = try await downloadFile(from: url, fileName: fileName)
        defer { try? FileManager.default.removeItem(at: localFile) }
        try await PHPhotoLibrary.shared().performChanges {
            if isVideo {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: localFile)
            } else {
                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: localFile)
            }
        }
    }

    func clearDiskCache() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: diskDir)
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)
    }

    func diskCacheBytes() -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: diskDir, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    private func diskPath(for url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return diskDir.appendingPathComponent(hex)
    }
}
