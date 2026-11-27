import Testing
import WebKit
@testable import AverageHumanCore

/// A slow image must not prevent parsing, adapting and sizing the already-cached body.
@MainActor
struct EmailProgressiveLoadingTests {
    private final class SlowImage: NSObject, WKURLSchemeHandler {
        var pending: [WKURLSchemeTask] = []
        func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) { pending.append(urlSchemeTask) }
        func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
    }
    private final class Ready: NSObject, WKScriptMessageHandler {
        var height = 0.0
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            height = message.body as? Double ?? 0
        }
    }
    @Test func bodyReadyWhileImageStillPending() async throws {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        config.suppressesIncrementalRendering = false
        let image = SlowImage(), ready = Ready()
        config.setURLSchemeHandler(image, forURLScheme: "slowimage")
        config.userContentController.add(ready, contentWorld: .defaultClient, name: "ready")
        config.userContentController.addUserScript(WKUserScript(source: EmailDarkAppearance.script + ";averagehumanSetDark(true);window.webkit.messageHandlers.ready.postMessage(document.body.getBoundingClientRect().height);", injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 700, height: 400), configuration: config)
        view.loadHTMLString("<body style='background:white;color:black'><p>Cached email body available now.</p><img width='200' height='100' src='slowimage://example.test/image'></body>", baseURL: nil)
        for _ in 0..<100 where ready.height == 0 {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(ready.height > 0)
        #expect(!image.pending.isEmpty)
        #expect(view.isLoading)
        let color = try await view.evaluateJavaScript("getComputedStyle(document.body).backgroundColor", in: nil, contentWorld: .defaultClient) as? String
        #expect(color == "rgb(35, 35, 35)")
        view.stopLoading()
        config.userContentController.removeScriptMessageHandler(forName: "ready", contentWorld: .defaultClient)
    }
}
