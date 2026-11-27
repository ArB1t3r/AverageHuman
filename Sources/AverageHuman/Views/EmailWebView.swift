import AppKit
import AverageHumanCore
import SwiftUI
import WebKit

/// Renders one message body. JavaScript in the message is disabled, links open in your browser,
/// and the view sizes itself to its content so a thread scrolls as one page.
struct EmailWebView: NSViewRepresentable {
    typealias InlineImageLoader = @MainActor (String) async -> (data: Data, mimeType: String)?

    @AppStorage("privacy.preloadRemoteContent") private var preloadRemote = false
    private var cacheOnly: Bool { speculative && !preloadRemote }
    let html: String
    var account: String? = nil
    var adaptiveDark = false
    @Binding var height: CGFloat
    /// Supplies images the body links with `cid:`. They're part of the message, not remote content.
    var inlineImage: InlineImageLoader?
    var onReady: (() -> Void)? = nil
    var onInvalidated: ((ReaderFailure) -> Void)? = nil
    var speculative = false
    var networkGate: WKContentRuleList? = nil
    var isPresented = true

    func makeCoordinator() -> Coordinator {
        Coordinator(height: $height, onReady: onReady)
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        if let account {
            context.coordinator.remoteImages.account = account
            context.coordinator.remoteImages.cacheOnly = cacheOnly
            configuration.setURLSchemeHandler(context.coordinator.remoteImages, forURLScheme: "ah-image-http")
            configuration.setURLSchemeHandler(context.coordinator.remoteImages, forURLScheme: "ah-image-https")
        }
        // Do not hold the entire body behind slow remote images or attachments.
        configuration.suppressesIncrementalRendering = false
        context.coordinator.inlineImages.load = inlineImage
        context.coordinator.inlineImages.cacheOnly = speculative
        if !WKWebView.handlesURLScheme("cid") {
            configuration.setURLSchemeHandler(context.coordinator.inlineImages, forURLScheme: "cid")
        }

        // Measuring runs in AverageHuman's own script world, which works even with the page's JavaScript disabled.
        let controller = configuration.userContentController
        if cacheOnly, let networkGate {
            controller.add(networkGate)
            context.coordinator.blocker = networkGate
        }
        controller.add(context.coordinator, contentWorld: .defaultClient, name: "height")
        controller.addUserScript(WKUserScript(
            source: """
            // The content's own height. scrollHeight, and the root element in quirks mode (most HTML mail has no
            // doctype), never drop below the view's height, so a message that got shorter (quotes folded away)
            // would keep its old, taller view. A range over the body measures only what's actually drawn.
            const report = () => {
              const body = document.body;
              if (!body) return;
              const range = document.createRange();
              range.selectNodeContents(body);
              const style = getComputedStyle(body);
              const bottom = range.getBoundingClientRect().bottom + window.scrollY
                + parseFloat(style.paddingBottom || 0) + parseFloat(style.marginBottom || 0);
              window.webkit.messageHandlers.height.postMessage(Math.ceil(bottom));
            };
            window.averagehumanReportHeight = report;
            const observer = new ResizeObserver(report);
            observer.observe(document.documentElement);
            if (document.body) observer.observe(document.body);
            report();
            """,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: .defaultClient
        ))
        controller.addUserScript(WKUserScript(source: EmailQuoteFolding.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        controller.add(context.coordinator, contentWorld: .defaultClient, name: "renderReady")
        controller.addUserScript(WKUserScript(source: EmailDarkAppearance.script + "\nwindow.averagehumanSetDark(\(adaptiveDark ? "true" : "false"));", injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))

        // Runs after quote folding and color adaptation. Do not wait for remote images/load.
        controller.addUserScript(WKUserScript(source: """
            const cachedImages = Array.from(document.images).map(img => img.decode().catch(() => {}));
            Promise.race([Promise.all([...cachedImages, document.fonts.ready]), new Promise(resolve => setTimeout(resolve, \(speculative && preloadRemote ? 1500 : 150)))]).then(() => {
              requestAnimationFrame(() => {
                window.averagehumanReportHeight?.();
                requestAnimationFrame(() => window.webkit.messageHandlers.renderReady.postMessage(true));
              });
            });
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))

        let webView = PassthroughWebView(frame: .zero, configuration: configuration)
        // Stable original palette: sender dark-mode media queries must not compete with
        // our reversible adaptation or change a preserved template with the system theme.
        webView.appearance = NSAppearance(named: .aqua)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsMagnification = true
        context.coordinator.onInvalidated = onInvalidated
        context.coordinator.webView = webView
        context.coordinator.dark = adaptiveDark
        context.coordinator.load(html, cacheImages: account != nil, in: webView)
        context.coordinator.setPresented(isPresented, in: webView)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.onReady = onReady
        context.coordinator.onInvalidated = onInvalidated
        context.coordinator.inlineImages.load = inlineImage
        context.coordinator.inlineImages.cacheOnly = speculative
        context.coordinator.remoteImages.cacheOnly = cacheOnly
        if !cacheOnly { context.coordinator.activate(in: webView) }
        context.coordinator.setDark(adaptiveDark, in: webView)
        context.coordinator.load(html, cacheImages: account != nil, in: webView)
        context.coordinator.setPresented(isPresented, in: webView)
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "height", contentWorld: .defaultClient)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "renderReady", contentWorld: .defaultClient)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        @Binding var height: CGFloat
        let inlineImages = InlineImageHandler()
        let remoteImages: RemoteImageHandler
        private var imageRetryPolicy = ImageRetryPolicy()
        func setPresented(_ presented: Bool, in webView: WKWebView) {
            if imageRetryPolicy.setPresented(presented, now: ProcessInfo.processInfo.systemUptime),
               !remoteImages.cacheOnly {
                resumeImages(in: webView)
            }
        }
        var blocker: WKContentRuleList?
        func activate(in webView: WKWebView) {
            guard let blocker else { return }
            webView.configuration.userContentController.remove(blocker)
            self.blocker = nil
            resumeAfterNavigation = webView.isLoading
            resumeImages(in: webView)
        }
        private var resumeAfterNavigation = false
        private func resumeImages(in webView: WKWebView) {
            var resume = WarmReaderPolicy.resumeImages
            let missing = remoteImages.failedURLs
            if !missing.isEmpty, let data = try? JSONEncoder().encode(Array(missing)), let json = String(data: data, encoding: .utf8) {
                resume += """
                const missingBackgrounds = \(json);
                for (const node of document.querySelectorAll('*')) {
                    const bg = getComputedStyle(node).backgroundImage;
                    if (missingBackgrounds.some(url => bg.includes(url))) {
                        node.style.setProperty('background-image', 'none', 'important');
                        void node.offsetWidth;
                        node.style.setProperty('background-image', bg, 'important');
                    }
                }
                """
            }
            webView.evaluateJavaScript("(() => { " + resume + " })()", in: nil, in: .defaultClient) { _ in }
        }
        weak var webView: WKWebView?
        var onInvalidated: ((ReaderFailure) -> Void)?
        var onReady: (() -> Void)?
        private var announcedReady = false
        private var invalidated = false
        var dark = false
        func setDark(_ value: Bool, in webView: WKWebView) {
            guard dark != value else { return }
            dark = value
            applyDark(in: webView)
        }
        private func applyDark(in webView: WKWebView) {
            webView.evaluateJavaScript("window.averagehumanSetDark?.(\(dark ? "true" : "false"))", in: nil, in: .defaultClient) { _ in }
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            applyDark(in: webView)
            if resumeAfterNavigation {
                resumeAfterNavigation = false
                resumeImages(in: webView)
            }
        }
        private var loadedHTML: String?
        private var measured = ContentHeight()
        /// Set just before AverageHuman loads a message, so that load is the one navigation the view allows.
        private var allowsNextLoad = false

        init(height: Binding<CGFloat>, onReady: (() -> Void)?, remoteImages: RemoteImageHandler = RemoteImageHandler()) {
            self.remoteImages = remoteImages
            _height = height
            self.onReady = onReady
        }
        private func reveal() {
            guard !invalidated, !announcedReady else { return }
            announcedReady = true
            webView?.alphaValue = 1
            // SwiftUI applies the measured frame before promoting the incoming reader.
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.invalidated else { return }
                self.onReady?()
            }
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { navigationFailed(error) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { navigationFailed(error) }
        private func navigationFailed(_ error: Error) {
            let error = error as NSError
            // Superseded navigation / deliberate stopLoading is not a renderer failure.
            guard !(error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled) else { return }
            invalidate(ReaderFailure(kind: .navigationFailed, code: error.code))
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            invalidate(ReaderFailure(kind: .contentProcessTerminated))
        }
        private func invalidate(_ failure: ReaderFailure) {
            guard !invalidated else { return }
            invalidated = true
            loadedHTML = nil
            announcedReady = false
            // The owner retires this entire surface. Ignore late callbacks and do not
            // accidentally reload it during a SwiftUI update before it is dismantled.
            onInvalidated?(failure)
        }

        func load(_ html: String, cacheImages: Bool, in webView: WKWebView) {
            guard !invalidated, html != loadedHTML else { return }
            loadedHTML = html
            announcedReady = false
            webView.alphaValue = 0
            measured = ContentHeight()
            allowsNextLoad = true
            webView.loadHTMLString(cacheImages ? RemoteImageCache.document(html) : html, baseURL: nil)
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !invalidated, message.frameInfo.isMainFrame else { return }
            if message.name == "renderReady" { reveal(); return }
            guard let value = message.body as? Double, let newHeight = measured.report(value) else { return }
            height = newHeight
        }

        @MainActor
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            // AverageHuman's own load of the message is the only navigation allowed inside the view. Everything else
            // (meta refresh, frames, forms, file: or data: URLs) is cancelled.
            if allowsNextLoad, action.targetFrame?.isMainFrame == true, action.request.url?.absoluteString == "about:blank" {
                allowsNextLoad = false
                return .allow
            }
            // Clicked links open in the browser, but only ordinary web and mail links.
            if action.navigationType == .linkActivated, let url = action.request.url,
               ["http", "https", "mailto"].contains(url.scheme?.lowercased()) {
                NSWorkspace.shared.open(LinkTrackingCleaner.destination(for: url))
            }
            return .cancel
        }
    }
}

/// Hands scroll events to the enclosing SwiftUI scroll view, so wheel scrolling over a message scrolls the thread.
final class PassthroughWebView: WKWebView {
    override func scrollWheel(with event: NSEvent) {
        nextResponder?.scrollWheel(with: event)
    }
}

/// Answers `cid:` requests from a message body with the message's own attachments.
final class InlineImageHandler: NSObject, WKURLSchemeHandler {
    var load: EmailWebView.InlineImageLoader?
    var cacheOnly = false
    private var stopped: Set<ObjectIdentifier> = []

    @MainActor
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, let load else { return task.didFailWithError(URLError(.fileDoesNotExist)) }
        let contentId = String(url.absoluteString.dropFirst("cid:".count))
        let key = ObjectIdentifier(task), wasCacheOnly = cacheOnly
        Task { @MainActor in
            let decodedID = contentId.removingPercentEncoding ?? contentId
            var result = await load(decodedID)
            guard stopped.remove(key) == nil else { return }
            if result == nil, wasCacheOnly, !cacheOnly {
                result = await self.load?(decodedID)
            }
            // WebKit throws if a stopped task is answered.
            guard stopped.remove(key) == nil else { return }
            guard let result else { return task.didFailWithError(URLError(.fileDoesNotExist)) }
            task.didReceive(URLResponse(url: url, mimeType: result.mimeType, expectedContentLength: result.data.count, textEncodingName: nil))
            task.didReceive(result.data)
            task.didFinish()
        }
    }

    @MainActor
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        stopped.insert(ObjectIdentifier(task))
    }
}
