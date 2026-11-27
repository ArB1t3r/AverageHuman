import AppKit
import Testing
import WebKit
import SwiftUI
@testable import AverageHuman
import AverageHumanCore

@Suite("Remote image promotion", .serialized)
@MainActor
struct RemoteImageHandlerTests {
    private func eventually(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
    private func image() throws -> RemoteImageCache.Image {
        try JSONDecoder().decode(RemoteImageCache.Image.self, from: Data(#"{"data":"AQID","mime":"image/png"}"#.utf8))
    }

    @Test func promotionDuringCacheReadContinuesTheOriginalRequest() async throws {
        _ = NSApplication.shared
        var release: CheckedContinuation<RemoteImageCache.Image?, Never>?
        var policies: [Bool] = []
        let expected = try image()
        let handler = RemoteImageHandler { _, _, cacheOnly in
            policies.append(cacheOnly)
            if cacheOnly { return await withCheckedContinuation { release = $0 } }
            return expected
        }
        let view = WKWebView()
        let request = ImageSchemeTask()
        handler.webView(view, start: request)
        try await eventually { release != nil }
        #expect(handler.failedURLs.isEmpty) // Pending is not failed.
        handler.cacheOnly = false
        release?.resume(returning: nil)
        try await eventually { request.finished || request.failed }
        #expect(policies == [true, false])
        #expect(request.finished && !request.failed)
        #expect(request.data == expected.data)
        #expect(handler.failedURLs.isEmpty)
    }

    @Test func speculativeMissNeverStartsNetworkAndCanBeRetried() async throws {
        var policies: [Bool] = []
        let expected = try image()
        let handler = RemoteImageHandler { _, _, cacheOnly in
            policies.append(cacheOnly)
            return cacheOnly ? nil : expected
        }
        let view = WKWebView()
        let first = ImageSchemeTask()
        handler.webView(view, start: first)
        try await eventually { first.failed }
        #expect(policies == [true])
        #expect(handler.failedURLs.count == 1)
        handler.cacheOnly = false
        let second = ImageSchemeTask()
        handler.webView(view, start: second)
        try await eventually { second.finished }
        #expect(policies == [true, false])
        #expect(handler.failedURLs.isEmpty)
    }

    @Test func inlineImagePromotionUsesCurrentLoader() async throws {
        var release: CheckedContinuation<(data: Data, mimeType: String)?, Never>?
        let handler = InlineImageHandler()
        handler.cacheOnly = true
        handler.load = { _ in await withCheckedContinuation { release = $0 } }
        let view = WKWebView()
        let request = ImageSchemeTask(url: "cid:logo")
        handler.webView(view, start: request)
        try await eventually { release != nil }
        handler.cacheOnly = false
        handler.load = { _ in (Data([4, 5, 6]), "image/png") }
        release?.resume(returning: nil)
        try await eventually { request.finished || request.failed }
        #expect(request.finished && !request.failed)
        #expect(request.data == Data([4, 5, 6]))
    }

    @Test(arguments: [true, false]) func retainedWebViewRetriesFailedImageOnlyOnReopening(recovers: Bool) async throws {
        _ = NSApplication.shared
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=")!
        let data = try JSONSerialization.data(withJSONObject: ["data": png.base64EncodedString(), "mime": "image/png"])
        let expected = try JSONDecoder().decode(RemoteImageCache.Image.self, from: data)
        var attempts = 0
        let handler = RemoteImageHandler { _, _, _ in
            attempts += 1
            return attempts == 1 || !recovers ? nil : expected
        }
        handler.cacheOnly = false
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(handler, forURLScheme: "ah-image-https")
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 500, height: 300), configuration: config)
        let coordinator = EmailWebView.Coordinator(height: .constant(40), onReady: nil, remoteImages: handler)
        view.navigationDelegate = coordinator
        defer { view.stopLoading() }
        coordinator.load("<meta content=\"img-src * data: cid:\"><img id='logo' src='https://example.invalid/logo.png'>", cacheImages: true, in: view)
        coordinator.setPresented(true, in: view)
        try await eventually { attempts == 1 && !handler.failedURLs.isEmpty && !view.isLoading }
        for _ in 0..<5 { coordinator.setPresented(true, in: view) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(attempts == 1) // Updates and failure callbacks do not trigger retries.
        coordinator.setPresented(false, in: view)
        coordinator.setPresented(true, in: view)
        try await eventually { attempts == 2 }
        var loaded = false
        for _ in 0..<(recovers ? 200 : 1) {
            loaded = (try? await view.evaluateJavaScript("document.getElementById('logo').naturalWidth", in: nil, contentWorld: .defaultClient)) as? Int == 1
            if loaded { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(loaded == recovers)
        #expect(attempts == 2)
        #expect(handler.failedURLs.isEmpty == recovers)
        coordinator.setPresented(false, in: view)
        coordinator.setPresented(true, in: view)
        try await Task.sleep(for: .milliseconds(50))
        #expect(attempts == 2)
    }

    @Test func stoppedRequestIsNotAnsweredOrPromoted() async throws {
        var release: CheckedContinuation<RemoteImageCache.Image?, Never>?
        var calls = 0
        let handler = RemoteImageHandler { _, _, _ in
            calls += 1
            return await withCheckedContinuation { release = $0 }
        }
        let view = WKWebView()
        let request = ImageSchemeTask()
        handler.webView(view, start: request)
        try await eventually { release != nil }
        handler.webView(view, stop: request)
        handler.cacheOnly = false
        release?.resume(returning: nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(calls == 1)
        #expect(!request.finished && !request.failed && request.data.isEmpty)
    }
}

private final class ImageSchemeTask: NSObject, WKURLSchemeTask {
    let request: URLRequest
    init(url: String = "ah-image-https://example.invalid/logo.png") {
        request = URLRequest(url: URL(string: url)!)
    }
    var finished = false
    var failed = false
    var data = Data()
    func didReceive(_ response: URLResponse) {}
    func didReceive(_ data: Data) { self.data.append(data) }
    func didFinish() { finished = true }
    func didFailWithError(_ error: Error) { failed = true }
}
