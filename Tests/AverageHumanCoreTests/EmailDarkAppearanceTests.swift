import Testing
import WebKit
@testable import AverageHumanCore

@MainActor
struct EmailDarkAppearanceTests {
    private func page(_ html: String) async throws -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(WKUserScript(source: EmailDarkAppearance.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 700, height: 400), configuration: config)
        web.appearance = NSAppearance(named: .aqua)
        web.loadHTMLString(html, baseURL: nil)
        for _ in 0..<100 {
            if (try? await web.evaluateJavaScript("typeof window.averagehumanSetDark", in: nil, contentWorld: .defaultClient)) as? String == "function" { return web }
            try await Task.sleep(for: .milliseconds(30))
        }
        throw DatabaseError(message: "Test WebKit document did not load")
    }
    private func js(_ code: String, _ web: WKWebView) async throws -> String {
        (try await web.evaluateJavaScript(code, in: nil, contentWorld: .defaultClient)) as? String ?? ""
    }
    @Test func senderDarkMediaQueryDoesNotOverrideOriginalPalette() async throws {
        let web = try await page("<style>body{background:white;color:black}@media(prefers-color-scheme:dark){body{background:#333!important;color:white!important}}</style><body>Template</body>")
        #expect(try await js("String(matchMedia('(prefers-color-scheme:dark)').matches)", web) == "false")
        #expect(try await js("getComputedStyle(document.body).backgroundColor", web) == "rgb(255, 255, 255)")
        _ = try await js("averagehumanSetDark(true)", web)
        #expect(try await js("getComputedStyle(document.body).backgroundColor", web) == "rgb(35, 35, 35)")
        _ = try await js("averagehumanSetDark(false)", web)
        #expect(try await js("getComputedStyle(document.body).backgroundColor", web) == "rgb(255, 255, 255)")
    }
    @Test func lightHTMLAdaptsAndRestoresExactly() async throws {
        let web = try await page("<html><body style='background:white;color:black'><table bgcolor='#fff'><tr><td id='text' style='color:rgb(20,20,20)!important'>Hello <a id='link' href='https://example.com'>Link</a></td></tr></table></body></html>")
        let original = try await js("document.getElementById('text').getAttribute('style')", web)
        _ = try await js("window.averagehumanSetDark(true)", web)
        #expect(try await js("getComputedStyle(document.body).backgroundColor", web) == "rgb(35, 35, 35)")
        #expect(try await js("getComputedStyle(document.getElementById('text')).color", web) != "rgb(20, 20, 20)")
        _ = try await js("window.averagehumanSetDark(false)", web)
        #expect(try await js("getComputedStyle(document.body).backgroundColor", web) == "rgb(255, 255, 255)")
        #expect(try await js("document.getElementById('text').style.getPropertyPriority('color')", web) == "important")
        #expect(try await js("document.getElementById('text').style.getPropertyValue('color')", web) == "rgb(20, 20, 20)")
        #expect(!original.isEmpty)
    }
    @Test func imagesAndComplexBackgroundsArePreserved() async throws {
        let web = try await page("<body style='background:white;color:black'><div id='panel' style='background-image:linear-gradient(white,#eee)'><span id='child'>Brand text</span></div><img id='image' src='data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7'><a id='button' style='background:#1264dd;color:white'>Button</a></body>")
        let source = try await js("document.getElementById('image').src", web)
        _ = try await js("window.averagehumanSetDark(true)", web)
        #expect(try await js("getComputedStyle(document.getElementById('child')).color", web) != "rgb(0, 0, 0)")
        #expect(try await js("document.getElementById('image').src", web) == source)
        #expect(try await js("getComputedStyle(document.getElementById('image')).filter", web) == "none")
        #expect(try await js("getComputedStyle(document.getElementById('button')).color", web) == "rgb(255, 255, 255)")
    }
    @Test func senderScriptsStayDisabled() async throws {
        let web = try await page("<body><script>document.body.setAttribute('data-sender-ran','yes')</script><p>Safe text</p></body>")
        _ = try await js("window.averagehumanSetDark(true)", web)
        #expect(try await js("document.body.getAttribute('data-sender-ran') || 'no'", web) == "no")
    }
    @Test func gradientsBordersAndRepeatedToggleRestore() async throws {
        let web = try await page("<body style='background:white;color:black'><div id='panel' style='background-image:linear-gradient(white,#eee);border-top:1px solid #ddd;border-left:2px solid red!important'>Hello</div></body>")
        let before = try await js("document.getElementById('panel').style.cssText", web)
        for _ in 0..<3 {
            _ = try await js("averagehumanSetDark(true)", web)
            let gradient = try await js("getComputedStyle(document.getElementById('panel')).backgroundImage", web)
            #expect(!gradient.contains("255, 255, 255"))
            #expect(try await js("getComputedStyle(document.getElementById('panel')).borderLeftColor", web) == "rgb(255, 0, 0)")
            _ = try await js("averagehumanSetDark(false)", web)
            #expect(try await js("document.getElementById('panel').style.cssText", web) == before)
        }
    }
    @Test func nativeDarkAndBackgroundArtworkRemainReadable() async throws {
        let web = try await page("<body style='background:#181818;color:#eee'><p id='native'>Already dark</p><div id='art' style='background:white url(data:image/png;base64,AA);color:black'><span id='caption'>Artwork</span></div></body>")
        _ = try await js("averagehumanSetDark(true)", web)
        #expect(try await js("getComputedStyle(document.body).backgroundColor", web) == "rgb(24, 24, 24)")
        #expect(try await js("getComputedStyle(document.getElementById('native')).color", web) == "rgb(238, 238, 238)")
        #expect(try await js("getComputedStyle(document.getElementById('caption')).color", web) == "rgb(0, 0, 0)")
        #expect(try await js("getComputedStyle(document.getElementById('art')).backgroundColor", web) == "rgb(255, 255, 255)")
    }
    @Test func mappedTextHasReadableContrast() async throws {
        let web = try await page("<body style='background:white;color:black'>" + ["black", "#888", "blue", "#007700", "#cc0000"].map { "<p style='color:\($0)'>Text</p>" }.joined() + "</body>")
        _ = try await js("averagehumanSetDark(true)", web)
        let minimum = try await js("""
        (()=>{const lum=s=>s.match(/[\\d.]+/g).slice(0,3).map(Number).map(x=>{x/=255;return x<=.04045?x/12.92:Math.pow((x+.055)/1.055,2.4)}).reduce((v,x,i)=>v+x*[.2126,.7152,.0722][i],0);const bg=lum(getComputedStyle(document.body).backgroundColor);return String(Math.min(...[...document.querySelectorAll('p')].map(n=>(lum(getComputedStyle(n).color)+.05)/(bg+.05))));})()
        """, web)
        #expect((Double(minimum) ?? 0) >= 4.5)
    }

    @Test func blockedImagesDoNotBecomeWhitePlaceholders() async throws {
        let web = try await page("<meta http-equiv='Content-Security-Policy' content=\"default-src 'none';style-src 'unsafe-inline'\"><body style='background:white'><img id='blocked' width='400' height='200' src='https://example.invalid/tracker.png'></body>")
        _ = try await js("averagehumanSetDark(true)", web)
        #expect(try await js("getComputedStyle(document.getElementById('blocked')).backgroundColor", web) != "rgb(255, 255, 255)")
        #expect(try await js("String(document.getElementById('blocked').naturalWidth)", web) == "0")
    }

}
