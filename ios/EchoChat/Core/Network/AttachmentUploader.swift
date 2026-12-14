import CryptoKit
import Foundation
import UIKit

nonisolated struct DirectUploadPartTarget: Decodable, Sendable {
    let partNumber: Int
    let offset: Int64
    let sizeBytes: Int64
    let url: String

    enum CodingKeys: String, CodingKey {
        case offset, url
        case partNumber = "part_number"
        case sizeBytes = "size_bytes"
    }
}

nonisolated struct DirectUploadMultipart: Decodable, Sendable {
    let ossUploadId: String
    let parts: [DirectUploadPartTarget]

    enum CodingKeys: String, CodingKey {
        case parts
        case ossUploadId = "oss_upload_id"
    }
}

nonisolated struct DirectUploadTarget: Decodable, Sendable {
    let mode: String
    let url: String?
    let headers: [String: String]?
    let multipart: DirectUploadMultipart?
}

nonisolated struct CreateUploadSessionResponse: Decodable, Sendable {
    let uploadId: String
    let receivedBytes: Int64
    let deduplicated: Bool?
    let directUpload: DirectUploadTarget?

    enum CodingKeys: String, CodingKey {
        case deduplicated
        case uploadId = "upload_id"
        case receivedBytes = "received_bytes"
        case directUpload = "direct_upload"
    }
}

/// Uploads photos & arbitrary files using the server's SHA-256 deduplication +
/// Aliyun OSS V4 presigned direct PUT (with automatic server chunked fallback)
/// and Telegram-style 1600px JPEG photo compression to save OSS egress & upload time.
nonisolated struct AttachmentUploader: Sendable {
    private let api: APIClient

    init(api: APIClient = APIClient()) {
        self.api = api
    }

    /// Compress a UIImage to max 1600px longest edge JPEG (quality 0.80) for standard photo mode.
    static func compressPhoto(_ image: UIImage, maxEdge: CGFloat = 1600, quality: CGFloat = 0.80) -> Data? {
        let size = image.size
        let longest = max(size.width, size.height)
        let targetImage: UIImage
        if longest > maxEdge && longest > 0 {
            let scale = maxEdge / longest
            let newSize = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
            targetImage = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: newSize))
            }
        } else {
            targetImage = image
        }
        return targetImage.jpegData(compressionQuality: quality)
    }

    static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func upload(
        token: String,
        chatId: String,
        data: Data,
        fileName: String,
        mimeType: String,
        caption: String = "",
        replyTo: String? = nil,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> ChatMessage {
        onProgress(0.05)
        let hash = Self.sha256Hex(data)

        struct CreatePayload: Encodable {
            let file_name: String
            let mime_type: String
            let size_bytes: Int64
            let fingerprint: String
            let content_hash: String
        }
        let session: CreateUploadSessionResponse = try await api.json(
            "POST",
            path: "/api/chats/\(chatId)/attachments/uploads",
            token: token,
            body: CreatePayload(
                file_name: fileName,
                mime_type: mimeType,
                size_bytes: Int64(data.count),
                fingerprint: "\(fileName):\(data.count):\(Int(Date().timeIntervalSince1970))",
                content_hash: hash
            )
        )

        var completedOSSUploadId: String?
        var completedParts: [[String: Any]]?

        if session.deduplicated == true {
            onProgress(0.95)
        } else if let direct = session.directUpload {
            if direct.mode == "multipart", let mp = direct.multipart, !mp.parts.isEmpty {
                var etags: [(Int, String)] = []
                for (idx, part) in mp.parts.enumerated() {
                    let start = Int(part.offset)
                    let end = min(data.count, start + Int(part.sizeBytes))
                    let slice = data.subdata(in: start..<end)
                    let etag = try await putToOSS(urlString: part.url, data: slice, headers: direct.headers ?? [:])
                    etags.append((part.partNumber, etag))
                    onProgress(0.1 + 0.84 * Double(idx + 1) / Double(mp.parts.count))
                }
                completedOSSUploadId = mp.ossUploadId
                completedParts = etags.map { ["part_number": $0.0, "etag": $0.1] }
            } else if let urlString = direct.url {
                _ = try await putToOSS(urlString: urlString, data: data, headers: direct.headers ?? [:])
                onProgress(0.94)
            } else {
                try await uploadChunks(token: token, uploadId: session.uploadId, data: data, startOffset: session.receivedBytes, onProgress: onProgress)
            }
        } else {
            try await uploadChunks(token: token, uploadId: session.uploadId, data: data, startOffset: session.receivedBytes, onProgress: onProgress)
        }

        // Complete upload session and publish message.
        var completeDict: [String: Any] = [
            "content": caption,
            "is_sensitive": false,
        ]
        if let replyTo, !replyTo.isEmpty { completeDict["reply_to"] = replyTo }
        if let completedOSSUploadId, let completedParts {
            completeDict["oss_upload_id"] = completedOSSUploadId
            completeDict["parts"] = completedParts
        }
        let bodyData = try JSONSerialization.data(withJSONObject: completeDict)
        let (respData, _) = try await api.requestData(
            method: "POST",
            path: "/api/attachments/uploads/\(session.uploadId)/complete",
            token: token,
            body: bodyData,
            contentType: "application/json"
        )
        onProgress(1.0)
        return try JSONDecoder().decode(ChatMessage.self, from: respData)
    }

    private func putToOSS(urlString: String, data: Data, headers: [String: String]) async throws -> String {
        guard let url = URL(string: urlString) else { throw APIError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.timeoutInterval = 180
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        let (_, response) = try await URLSession.shared.upload(for: req, from: data)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw APIError.httpStatus(code, "直传 OSS 失败 (\(code))")
        }
        return http.value(forHTTPHeaderField: "ETag") ?? ""
    }

    private func uploadChunks(
        token: String,
        uploadId: String,
        data: Data,
        startOffset: Int64,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let chunkSize = 1024 * 1024
        var offset = Int(startOffset)
        while offset < data.count {
            let end = min(offset + chunkSize, data.count)
            let chunk = data.subdata(in: offset..<end)
            _ = try await api.requestData(
                method: "PUT",
                path: "/api/attachments/uploads/\(uploadId)/chunks",
                token: token,
                query: [("offset", String(offset))],
                body: chunk,
                contentType: "application/octet-stream"
            )
            offset = end
            onProgress(0.1 + 0.84 * Double(offset) / Double(max(1, data.count)))
        }
    }
}
