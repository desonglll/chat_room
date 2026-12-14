import Foundation
import Photos
import UIKit

enum MediaSaveError: Error {
    case invalidURL
    case httpStatus(Int)
    case photoPermissionDenied
}

/// Strips `Authorization` on cross-host HTTP redirects (e.g. API -> Aliyun OSS presigned URL)
/// so OSS never rejects the request with `InvalidArgument: Only one auth mechanism allowed`.
private final class RedirectAuthStripper: NSObject, URLSessionTaskDelegate, Sendable {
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

/// Streams remote attachments directly to disk and saves to iOS Photos or opens the native share sheet.
enum NativeMediaSaver {
    private static let downloadSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 180
        return URLSession(configuration: config, delegate: RedirectAuthStripper(), delegateQueue: nil)
    }()

    static func downloadToTempFile(urlString: String, fileName: String, authToken: String?) async throws -> URL {
        guard let url = URL(string: urlString) else {
            throw MediaSaveError.invalidURL
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 120
        // Capability-signed attachment URLs (`?key=...`) do not need Bearer auth; only send it
        // on non-capability endpoints (and RedirectAuthStripper clears it across hosts).
        let isCapabilityURL = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.contains(where: { $0.name == "key" }) == true
        if !isCapabilityURL, let token = authToken, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (tempURL, response) = try await downloadSession.download(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw MediaSaveError.httpStatus(http.statusCode)
        }
        let safeName = sanitizedFileName(fileName.isEmpty ? (response.suggestedFilename ?? "attachment") : fileName)
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("echo-downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let destURL = dir.appendingPathComponent("\(UUID().uuidString)-\(safeName)")
        if FileManager.default.fileExists(atPath: destURL.path) {
            try? FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.moveItem(at: tempURL, to: destURL)
        return destURL
    }

    static func saveToPhotos(fileURL: URL, isVideo: Bool) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw MediaSaveError.photoPermissionDenied
        }
        try await PHPhotoLibrary.shared().performChanges {
            if isVideo {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: fileURL)
            } else {
                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: fileURL)
            }
        }
    }

    @MainActor
    static func presentShareSheet(fileURL: URL, from viewController: UIViewController?) {
        guard let presenter = viewController else { return }
        let activity = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX,
                y: presenter.view.bounds.midY,
                width: 1,
                height: 1
            )
            popover.permittedArrowDirections = []
        }
        presenter.present(activity, animated: true)
    }

    private static func sanitizedFileName(_ raw: String) -> String {
        let lastComponent = (raw as NSString).lastPathComponent
        let cleaned = lastComponent.replacingOccurrences(of: "/", with: "_")
        return cleaned.isEmpty ? "attachment" : cleaned
    }
}
