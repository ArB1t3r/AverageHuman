import Foundation
import Testing
@testable import AverageHumanCore

struct RemoteImageCacheTests {
    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=")!

    @Test func streamedResponseStopsAtLimitAndAcceptsExactLimit() async throws {
        let small = AsyncStream<UInt8> { continuation in
            for byte: UInt8 in [1, 2, 3] { continuation.yield(byte) }
            continuation.finish()
        }
        #expect(try await RemoteImageCache.boundedData(small, limit: 3) == Data([1, 2, 3]))
        // Never finishes: exceeding the budget must return without waiting for EOF.
        let oversized = AsyncStream<UInt8> { continuation in
            for byte: UInt8 in [1, 2, 3, 4] { continuation.yield(byte) }
        }
        #expect(try await RemoteImageCache.boundedData(oversized, limit: 3) == nil)
    }

    @Test func genericCDNContentTypeUsesActualImageFormat() {
        for mime in [nil, "application/octet-stream", "binary/octet-stream", "text/plain", "Application/Octet-Stream; charset=binary"] as [String?] {
            #expect(RemoteImageCache.imageMIMEType(data: png, declared: mime) == "image/png")
        }
        #expect(RemoteImageCache.imageMIMEType(data: png, declared: "image/png") == "image/png")
    }

    @Test func nonImagesAndErrorPagesAreNotAcceptedAsGenericImages() {
        for body in ["<html>Access denied</html>", "not an image", "", "<svg onload='alert(1)'></svg>"] {
            #expect(RemoteImageCache.imageMIMEType(data: Data(body.utf8), declared: "application/octet-stream") == nil)
        }
        #expect(RemoteImageCache.imageMIMEType(data: png, declared: "text/html") == nil)
    }

    @Test func rewritingPreservesBlockingAndLinks() {
        let blocked = "<meta content=\"img-src data: cid:\"><img src='https://example.com/a'><a href='https://example.com'>Link</a>"
        #expect(RemoteImageCache.document(blocked) == blocked)
        let allowed = blocked.replacingOccurrences(of: "img-src data:", with: "img-src * data:")
        let transformed = RemoteImageCache.document(allowed)
        #expect(transformed.contains("src='ah-image-https://example.com/a'"))
        #expect(transformed.contains("href='https://example.com'"))
        #expect(transformed.contains("ah-image-http: ah-image-https:"))
        #expect(RemoteImageCache.document("<img src='cid:logo'><img src='data:image/png;base64,AA'>").contains("src='cid:logo'"))
    }
    @Test func speculativeImagesUseOnlyEncryptedCacheAcrossInstances() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = OfflineFileCache()
        try await disk.configure(root: root, key: Data(repeating: 3, count: 32))
        let url = URL(string: "https://example.invalid/image.png")!
        let image = RemoteImageCache.Image(data: Data([1, 2, 3]), mime: "image/png")
        await disk.write(try JSONEncoder().encode(image), account: "a", id: "remote-image-v1:" + url.absoluteString)
        let first = RemoteImageCache(disk: disk)
        #expect(await first.image(url: url, account: "a", cacheOnly: true)?.data == image.data)
        #expect(await first.image(url: url, account: "b", cacheOnly: true) == nil)
        let second = RemoteImageCache(disk: disk)
        #expect(await second.image(url: url, account: "a", cacheOnly: true)?.data == image.data)
    }
}
