import Foundation
import Testing
import WebKit
@testable import AverageHumanCore

struct WarmReaderPolicyTests {
    private func message(_ html: String, id: String = "m", unread: Bool = false) -> MailMessage {
        MailMessage(id: id, account: "a", threadId: "t", bodyHTML: html, date: Date(), labels: unread ? [SystemLabel.unread] : [])
    }
    @Test func budgetsAndExternalStyleFallback() {
        #expect(WarmReaderPolicy.eligible([message("<p>Hello</p><img src='https://example.com/logo'>")]))
        #expect(!WarmReaderPolicy.eligible([message("<style>@import 'https://example.com/style';</style>")]))
        #expect(WarmReaderPolicy.eligible([message("<div style='background:url(https://example.com/bg)'>")]))
        #expect(!WarmReaderPolicy.eligible([message(String(repeating: "x", count: 2049 * 1024))]))
        #expect(!WarmReaderPolicy.eligible((0..<9).map { message("Hi", id: String($0), unread: true) }))
        #expect(!WarmReaderPolicy.eligible((0..<101).map { message("Hi", id: String($0)) }))
    }
    @Test func remotePreparationRequiresOptInAndKeepsBudgets() {
        let remote = message("<link rel='stylesheet' href='https://example.com/style'><style>@font-face {src:url('/font');}</style>")
        #expect(!WarmReaderPolicy.eligible([remote]))
        #expect(WarmReaderPolicy.eligible([remote], allowRemoteResources: true))
        #expect(!WarmReaderPolicy.eligible([message(String(repeating: "x", count: 2049 * 1024))], allowRemoteResources: true))
    }
    @Test func metadataAndLocalFontsDoNotPreventWarming() {
        #expect(WarmReaderPolicy.eligible([message("<link rel='preconnect' href='https://example.com'>")]))
        #expect(WarmReaderPolicy.eligible([message("<link rel='icon' href='https://example.com/icon'>")]))
        #expect(!WarmReaderPolicy.eligible([message("<link href='/style.css' rel='alternate stylesheet'>")]))
        #expect(!WarmReaderPolicy.eligible([message("<LINK REL=stylesheet href='/style.css'>")]))
        #expect(WarmReaderPolicy.eligible([message("<style>@font-face {font-family: Test; src: local('Arial');}</style>")]))
        #expect(!WarmReaderPolicy.eligible([message("<style>@font-face {src: local('Arial'), url('/font.woff');}</style>")]))
    }
    @Test func bodyChangesInvalidateButReadStateDoesNot() {
        let original = message("Hello")
        var readChange = original
        readChange.labels = [SystemLabel.unread]
        #expect(WarmReaderPolicy.sameBodies([original], [readChange]))
        #expect(!WarmReaderPolicy.sameBodies([original], [message("Edited")]))
        #expect(!WarmReaderPolicy.sameBodies([original], [message("Hello", id: "other")]))
    }
    @Test @MainActor func promotionPreservesLoadedPictureAndPendingImage() async throws {
        let view = WKWebView()
        defer { view.stopLoading() }
        let png = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII="
        view.loadHTMLString("<picture><source srcset='\(png)'><img id='loaded' src='\(png)'></picture><img id='pending'>", baseURL: nil)
        var ready = false
        for _ in 0..<200 {
            ready = (try? await view.evaluateJavaScript("document.getElementById('loaded')?.naturalWidth > 0", in: nil, contentWorld: .defaultClient)) as? Bool == true
            if ready { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(ready)
        _ = try await view.evaluateJavaScript("""
        window.changedSources = 0;
        new MutationObserver(records => { window.changedSources += records.length; })
          .observe(document.body, {subtree:true, attributes:true, attributeFilter:['src','srcset']});
        // Hold the DOM state of an image whose resource has not finished yet.
        Object.defineProperty(document.getElementById('pending'), 'complete', {value:false});
        document.getElementById('pending').setAttribute('src', '\(png)');
        """, in: nil, contentWorld: .defaultClient)
        _ = try await view.evaluateJavaScript("window.changedSources = 0;" + WarmReaderPolicy.resumeImages, in: nil, contentWorld: .defaultClient)
        let changed = try await view.evaluateJavaScript("window.changedSources", in: nil, contentWorld: .defaultClient) as? Int
        #expect(changed == 0)
        let width = try await view.evaluateJavaScript("document.getElementById('loaded').naturalWidth", in: nil, contentWorld: .defaultClient) as? Int
        #expect(width == 1)
    }
    @Test @MainActor func speculativeNetworkIsBlockedUntilPromotion() async throws {
        let server = LoopbackServer()
        let port = try await server.start()
        defer { server.stop() }
        let probe = CallbackProbe()
        let incoming = Task {
            let result = try await server.waitForCallback(timeout: .seconds(8))
            await probe.mark()
            return result
        }
        defer { incoming.cancel() }
        let rule: WKContentRuleList = try await withCheckedThrowingContinuation { continuation in
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "averagehuman-warm-test", encodedContentRuleList: WarmReaderPolicy.blockRules) { rule, error in
                if let rule { continuation.resume(returning: rule) }
                else { continuation.resume(throwing: error ?? DatabaseError(message: "Rule compilation failed")) }
            }
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.userContentController.add(rule)
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 700, height: 400), configuration: config)
        defer { view.stopLoading() }
        view.loadHTMLString("<html><body><p>Already laid out</p><img id='test' src='http://127.0.0.1:\(port)/?code=promoted&state=local-test'></body></html>", baseURL: nil)
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript("document.getElementById('test')?.complete", in: nil, contentWorld: .defaultClient)) as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(await probe.received == false)
        config.userContentController.remove(rule)
        _ = try await view.evaluateJavaScript(WarmReaderPolicy.resumeImages, in: nil, contentWorld: .defaultClient)
        let response = try await incoming.value
        #expect(response["code"] == "promoted")
        #expect(await probe.received)
    }
}

private actor CallbackProbe {
    var received = false
    func mark() { received = true }
}
