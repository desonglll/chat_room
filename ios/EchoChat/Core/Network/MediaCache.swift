import CryptoKit
import Foundation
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

/// High-performance two-tier native media cache (NSCache in-memory + persistent Caches/ disk)
/// so scrolling chats and re-opening photos consumes ZERO repeat OSS egress traffic.
final class MediaCache {
    static let shared = MediaCache()

    private let memory = NSCache<NSString, UIImage>()
    private let diskDir: URL
    private let downloadSession: URLSession

    private init() {
        memory.countLimit = 240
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

    func cachedImage(for url: URL) -> UIImage? {
        memory.object(forKey: url.absoluteString as NSString)
    }

    func image(for url: URL) async -> UIImage? {
        let key = url.absoluteString as NSString
        if let hit = memory.object(forKey: key) { return hit }
        let path = diskPath(for: url)
        if let data = try? Data(contentsOf: path), let img = UIImage(data: data) {
            memory.setObject(img, forKey: key, cost: data.count)
            return img
        }
        do {
            let (data, response) = try await downloadSession.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let img = UIImage(data: data) else {
                return nil
            }
            memory.setObject(img, forKey: key, cost: data.count)
            try? data.write(to: path, options: .atomic)
            return img
        } catch {
            return nil
        }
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
