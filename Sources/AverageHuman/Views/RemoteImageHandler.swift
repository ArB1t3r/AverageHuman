import WebKit
import AverageHumanCore

final class RemoteImageHandler: NSObject, WKURLSchemeHandler {
    var account = ""
    var cacheOnly = true
    var failedURLs: Set<String> = []
    typealias Loader = @MainActor (URL, String, Bool) async -> RemoteImageCache.Image?
    private let load: Loader
    init(load: @escaping Loader = { url, account, cacheOnly in
        await RemoteImageCache.shared.image(url: url, account: account, cacheOnly: cacheOnly)
    }) {
        self.load = load
        super.init()
    }
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    @MainActor func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let requested = task.request.url,
              let url = URL(string: String(requested.absoluteString.dropFirst("ah-image-".count))) else {
            task.didFailWithError(URLError(.badURL)); return
        }
        let id = ObjectIdentifier(task), account = account, cacheOnly = cacheOnly
        failedURLs.remove(requested.absoluteString)
        let load = load
        tasks[id] = Task { @MainActor [weak self] in
            var image = await load(url, account, cacheOnly)
            guard !Task.isCancelled, let self, self.tasks[id] != nil else { return }
            // Promotion can happen while the encrypted cache read is suspended. Finish the
            // same request with network permission instead of delivering a stale cache miss.
            if image == nil, cacheOnly, !self.cacheOnly {
                image = await load(url, account, false)
            }
            guard !Task.isCancelled, self.tasks.removeValue(forKey: id) != nil else { return }
            guard let image else {
                self.failedURLs.insert(requested.absoluteString)
                task.didFailWithError(URLError(.resourceUnavailable)); return
            }
            self.failedURLs.remove(requested.absoluteString)
            task.didReceive(URLResponse(url: requested, mimeType: image.mime, expectedContentLength: image.data.count, textEncodingName: nil))
            task.didReceive(image.data)
            task.didFinish()
        }
    }
    @MainActor func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        tasks.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }
}
