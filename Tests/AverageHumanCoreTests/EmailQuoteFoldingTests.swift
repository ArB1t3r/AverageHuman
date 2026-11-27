import Testing
import WebKit
@testable import AverageHumanCore

@MainActor
struct EmailQuoteFoldingTests {
    func page(_ body: String, dark: Bool = false, foldFirst: Bool = true) async throws -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        let colorScript = dark ? EmailDarkAppearance.script + ";averagehumanSetDark(true);" : ""
        let pipeline = foldFirst ? EmailQuoteFolding.script + colorScript : colorScript + EmailQuoteFolding.script
        config.userContentController.addUserScript(WKUserScript(source: "const start=performance.now();" + pipeline + ";window.foldTime=performance.now()-start;window.foldReady=true;", injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 700, height: 400), configuration: config)
        view.loadHTMLString("<html><body>" + body + "</body></html>", baseURL: nil)
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript("window.foldReady", in: nil, contentWorld: .defaultClient)) as? Bool == true { return view }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw DatabaseError(message: "Quote fixture did not load")
    }
    func js(_ code: String, _ view: WKWebView) async throws -> String {
        (try await view.evaluateJavaScript(code, in: nil, contentWorld: .defaultClient)) as? String ?? ""
    }
    @Test func longQuotedHistoryFoldsAndReopensWithoutLosingText() async throws {
        let history = String(repeating: "<p>Earlier message</p>", count: 2000)
        let view = try await page("<p>My reply</p><blockquote type='cite' id='quote'>" + history + "</blockquote>")
        #expect(try await js("getComputedStyle(document.getElementById('quote')).display", view) == "none")
        #expect(try await js("document.getElementById('quote').innerHTML", view) == history)
        _ = try await js("document.querySelector('[title=\"Show quoted text\"]').click()", view)
        #expect(try await js("getComputedStyle(document.getElementById('quote')).display", view) != "none")
        _ = try await js("document.querySelector('[title=\"Hide quoted text\"]').click()", view)
        #expect(try await js("getComputedStyle(document.getElementById('quote')).display", view) == "none")
    }
    @Test func forwardedOrQuoteOnlyMessagesStayVisible() async throws {
        for prefix in ["", "<p>Forwarded message</p>"] {
            let view = try await page(prefix + "<blockquote type='cite' id='quote'>Important content</blockquote>")
            #expect(try await js("getComputedStyle(document.getElementById('quote')).display", view) != "none")
        }
    }
    @Test func outlookSiblingHistoryIsFolded() async throws {
        let view = try await page("<p>New reply</p><hr><div id='divRplyFwdMsg'>From earlier sender</div><p id='old'>Old content</p>")
        #expect(try await js("getComputedStyle(document.getElementById('old')).display", view) == "none")
    }
    @Test func hiddenHistoryIsAdaptedOnlyWhenExpanded() async throws {
        let view = try await page("<p>My reply</p><blockquote type='cite' id='quote'><p id='old' style='color:rgb(20,20,20);background-color:white'>Old text</p></blockquote>", dark: true)
        #expect(try await js("document.getElementById('old').style.color", view) == "rgb(20, 20, 20)")
        _ = try await js("document.querySelector('[title=\"Show quoted text\"]').click()", view)
        #expect(try await js("getComputedStyle(document.getElementById('old')).color", view) != "rgb(20, 20, 20)")
        _ = try await js("document.querySelector('[title=\"Hide quoted text\"]').click()", view)
        #expect(try await js("getComputedStyle(document.getElementById('quote')).display", view) == "none")
        _ = try await js("averagehumanSetDark(false);document.querySelector('[title=\"Show quoted text\"]').click()", view)
        #expect(try await js("getComputedStyle(document.getElementById('old')).color", view) == "rgb(20, 20, 20)")
    }

    @Test func compareLongHistoryPipeline() async throws {
        let body = "<p>My reply</p><blockquote type='cite'>" + String(repeating: "<div style='background:white;color:black'><p>Earlier email text</p></div>", count: 3000) + "</blockquote>"
        for foldFirst in [false, true] {
            var times: [Double] = []
            for _ in 0..<3 {
                let view = try await page(body, dark: true, foldFirst: foldFirst)
                let duration = try await view.evaluateJavaScript("window.foldTime", in: nil, contentWorld: .defaultClient) as? Double ?? -1
                #expect(duration >= 0)
                times.append(duration)
                view.stopLoading()
            }
            print("Long history pipeline 6000 quoted elements foldFirst=\(foldFirst) median_ms=\(times.sorted()[1])")
        }
    }

}

extension EmailQuoteFoldingTests {
    @Test func gmailDivHistoryAndReplyAttributionFoldTogether() async throws {
        let view = try await page("<p>New answer</p><div class='gmail_quote'><div class='gmail_attr'>On Monday Alex wrote:</div><div id='history'>Older message</div></div>")
        #expect(try await js("getComputedStyle(document.querySelector('.gmail_quote')).display", view) == "none")
        #expect(try await js("document.querySelector('button').getAttribute('aria-expanded')", view) == "false")
        _ = try await js("document.querySelector('button').click()", view)
        #expect(try await js("document.querySelector('button').getAttribute('aria-expanded')", view) == "true")
    }
    @Test func ordinaryQuotationStaysVisibleAndScriptIsIdempotent() async throws {
        let view = try await page("<p>Please consider this:</p><blockquote id='ordinary'>A quotation in my new message.</blockquote><div class='protonmail_quote'>Old history</div>")
        #expect(try await js("getComputedStyle(document.getElementById('ordinary')).display", view) != "none")
        _ = try await js(EmailQuoteFolding.script, view)
        #expect(try await js("String(document.querySelectorAll('[data-averagehuman-quote-toggle]').length)", view) == "1")
    }
    @Test func attributionBeforeUnclassifiedQuoteFolds() async throws {
        let view = try await page("<p>My reply</p><div id='attribution'>On Monday Alex wrote:</div><blockquote id='history'>Previous message</blockquote>")
        #expect(try await js("getComputedStyle(document.getElementById('attribution')).display", view) == "none")
        #expect(try await js("getComputedStyle(document.getElementById('history')).display", view) == "none")
    }
}

extension EmailQuoteFoldingTests {
    @Test func flattenedHelpdeskAndOutlookHistoryFoldAtFirstHeader() async throws {
        for header in ["On Sun, 1 Nov 2026, Alex &lt;alex@example.com&gt; wrote:", "From: Alex &lt;alex@example.com&gt; Sent: Monday To: Me Subject: Re: Project"] {
            let view = try await page("<div><p id='new'>My current reply</p><p>" + header + "</p><p id='old'>Previous conversation</p><div class='gmail_quote'>Even older conversation</div></div>")
            #expect(try await js("document.getElementById('new').getBoundingClientRect().height > 0 ? 'visible' : 'hidden'", view) == "visible")
            #expect(try await js("document.getElementById('old').getBoundingClientRect().height > 0 ? 'visible' : 'hidden'", view) == "hidden")
            _ = try await js("document.querySelector('button').click()", view)
            #expect(try await js("document.getElementById('old').getBoundingClientRect().height > 0 ? 'visible' : 'hidden'", view) == "visible")
        }
    }
}
