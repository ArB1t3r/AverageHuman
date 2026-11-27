import Foundation
import Testing
import WebKit
@testable import AverageHumanCore

/// Opt-in comparison against the official npm API; never bundled with the app.
@MainActor
struct DarkAppearanceBenchmarkTests {
    @Test func compareEngines() async throws {
        guard let path = ProcessInfo.processInfo.environment["AVERAGEHUMAN_DARKREADER_BENCHMARK"] else { return }
        let external = try String(contentsOfFile: path, encoding: .utf8)
        for count in [100, 1_000, 5_000] {
            for engine in ["static", "darkreader"] {
                var times: [Double] = []
                for _ in 0..<3 {
                    let config = WKWebViewConfiguration()
                    config.defaultWebpagePreferences.allowsContentJavaScript = false
                    config.websiteDataStore = .nonPersistent()
                    let script = engine == "static" ? EmailDarkAppearance.script + ";averagehumanSetDark(true);" : external + """
                    ;DarkReader.setFetchMethod(() => Promise.reject(new Error('Remote access disabled')));
                    DarkReader.enable({darkSchemeBackgroundColor:'#232323',darkSchemeTextColor:'#e6e6e6'}, {ignoreImageAnalysis:['*'],disableStyleSheetsProxy:true,disableCustomElementRegistryProxy:true});
                    """
                    config.userContentController.addUserScript(WKUserScript(source: "window.benchStart=performance.now()", injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
                    config.userContentController.addUserScript(WKUserScript(source: script + ";getComputedStyle(document.body).color;window.benchTime=performance.now()-benchStart", injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
                    let web = WKWebView(frame: CGRect(x:0,y:0,width:700,height:500), configuration: config)
                    web.loadHTMLString("<meta http-equiv='Content-Security-Policy' content=\"default-src 'none'; style-src 'unsafe-inline'\"><body style='background:white;color:black'>" + String(repeating:"<div style='background:#fff;color:#222'><a href='https://example.com' style='color:blue'>Text</a></div>", count:count) + "</body>", baseURL:nil)
                    let previousCount = times.count
                    for _ in 0..<200 {
                        if let elapsed = try? await web.evaluateJavaScript("window.benchTime", in:nil, contentWorld:.defaultClient) as? Double {
                            try await Task.sleep(for:.milliseconds(150))
                            let state = try await web.evaluateJavaScript("JSON.stringify({body:getComputedStyle(document.body).backgroundColor, last:getComputedStyle(document.body.lastElementChild).color, styles:document.querySelectorAll(\"style\").length})", in:nil, contentWorld:.defaultClient)
                            print("DARK_STATE \(engine) \(count) \(String(describing:state))")
                            times.append(elapsed); break
                        }
                        try await Task.sleep(for:.milliseconds(20))
                    }
                    #expect(times.count == previousCount + 1)
                    web.stopLoading()
                }
                print("DARK_BENCH engine=\(engine) elements=\(count*2) ms=\(times.sorted())")
            }
        }
    }
}
