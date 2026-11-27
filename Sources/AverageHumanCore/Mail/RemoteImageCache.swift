import Foundation
import ImageIO
import os

/// Only sanitized <img src> resources use this cache. Speculation can read, never fetch.
public actor RemoteImageCache {
    public static let shared = RemoteImageCache()
    public struct Image: Codable, Sendable { public let data: Data; public let mime: String }
    private static let logger = Logger(subsystem: "app.averagehuman.mail", category: "ImageCache")
    private let disk: OfflineFileCache
    private let session: URLSession
    private var pending: [String: Task<Image?, Never>] = [:]
    public init(disk: OfflineFileCache = .shared) {
        self.disk = disk
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.httpMaximumConnectionsPerHost = 3
        session = URLSession(configuration: config)
    }
    public func image(url: URL, account: String, cacheOnly: Bool) async -> Image? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        let id = "remote-image-v1:" + url.absoluteString
        if let data = await disk.read(account: account, id: id),
           let image = try? JSONDecoder().decode(Image.self, from: data) {
            Self.logger.notice("image_cache_hit speculative=\(cacheOnly, privacy: .public) bytes=\(image.data.count, privacy: .public)")
            return image
        }
        guard !cacheOnly else { return nil }
        let key = account + "|" + id
        if let task = pending[key] { return await task.value }
        let session = session, disk = disk
        let task = Task<Image?, Never> {
            do {
                let (bytes, response) = try await session.bytes(from: url)
                defer { bytes.task.cancel() }
                let limit = 8 * 1024 * 1024
                guard let response = response as? HTTPURLResponse, response.statusCode == 200,
                      response.expectedContentLength <= limit else { return nil }
                guard let data = try await Self.boundedData(bytes, limit: limit) else { return nil }
                guard let mime = Self.imageMIMEType(data: data, declared: response.mimeType) else { return nil }
                let image = Image(data: data, mime: mime)
                Self.logger.notice("image_cache_download bytes=\(image.data.count, privacy: .public)")
                if let encoded = try? JSONEncoder().encode(image) { await disk.write(encoded, account: account, id: id) }
                return image
            } catch { return nil }
        }
        pending[key] = task
        let image = await task.value
        pending[key] = nil
        return image
    }
    /// Enforce the limit during transfer, including chunked or incorrectly declared responses.
    static func boundedData<S: AsyncSequence>(_ bytes: S, limit: Int) async throws -> Data? where S.Element == UInt8 {
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < limit else { return nil }
            data.append(byte)
        }
        return data
    }

    /// Some CDNs serve real images as generic binary data. Inspect metadata only (no pixel
    /// decoding) on this fallback path; never infer image content from a URL extension.
    static func imageMIMEType(data: Data, declared: String?) -> String? {
        let mime = declared?.split(separator: ";", maxSplits: 1).first?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let mime, mime.hasPrefix("image/") { return mime }
        guard mime == nil || mime == "application/octet-stream" || mime == "binary/octet-stream" || mime == "text/plain",
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              let identifier = CGImageSourceGetType(source) else { return nil }
        // Use ImageIO's detected format, independent of Launch Services MIME registrations.
        switch identifier as String {
        case "public.png": return "image/png"
        case "public.jpeg": return "image/jpeg"
        case "com.compuserve.gif": return "image/gif"
        case "org.webmproject.webp": return "image/webp"
        case "public.avif": return "image/avif"
        case "public.heic": return "image/heic"
        case "public.heif": return "image/heif"
        case "public.tiff": return "image/tiff"
        case "com.microsoft.bmp": return "image/bmp"
        case "com.microsoft.ico": return "image/x-icon"
        default: return nil
        }
    }

    /// Called only on already-sanitized HTML. Blocked image policy never gains custom-scheme permission.
    public static func document(_ html: String) -> String {
        guard html.contains("img-src * data: cid:") else { return html }
        var result = html.replacingOccurrences(of: "img-src * data: cid:", with: "img-src * data: cid: ah-image-http: ah-image-https:")
        // Background images have fixed CSS geometry and can use the same cache-only path.
        if let background = try? NSRegularExpression(pattern: #"(?i)(background(?:-image)?\s*:[^;{}<>]*?url\(\s*["']?)(https?)(://[^)\s"']+)"#) {
            result = background.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "$1ah-image-$2$3")
        }
        if let backgroundAttribute = try? NSRegularExpression(pattern: #"(?i)(\bbackground\s*=\s*["'])(https?)(://[^"']*)(["'])"#) {
            result = backgroundAttribute.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "$1ah-image-$2$3$4")
        }
        guard let tags = try? NSRegularExpression(pattern: #"(?i)<img\b[^>]*>"#),
              let src = try? NSRegularExpression(pattern: #"(?i)(\bsrc\s*=\s*["'])(https?)(://[^"']*)(["'])"#) else { return result }
        for match in tags.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            let tag = String(result[range])
            let rewritten = src.stringByReplacingMatches(in: tag, range: NSRange(tag.startIndex..., in: tag), withTemplate: "$1ah-image-$2$3$4")
            result.replaceSubrange(range, with: rewritten)
        }
        return result
    }
}
