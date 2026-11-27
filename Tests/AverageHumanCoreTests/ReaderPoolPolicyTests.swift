import Testing
@testable import AverageHumanCore

struct ReaderPoolPolicyTests {
    @Test func listCoversVisibleRandomAccessRatherThanOnlyNext() {
        let result = ReaderPoolPolicy.candidates(count: 200, selected: 40, visible: [35,36,37,38,39,40,41,42,43,44,45,46], reading: false)
        #expect(result.first == 40)
        #expect(Set(result) == Set(35...46))
        #expect(result.count == 12)
    }
    @Test func readingPreparesEightAheadAndThreeBehind() {
        #expect(ReaderPoolPolicy.candidates(count: 100, selected: 10, visible: [], reading: true) == [10,11,12,13,14,15,16,17,18,9,8,7])
        #expect(ReaderPoolPolicy.candidates(count: 2, selected: 1, visible: [], reading: true) == [1,0])
        #expect(ReaderPoolPolicy.candidates(count: 0, selected: 0, visible: [], reading: false).isEmpty)
    }
    @Test func backgroundsRouteToImageCacheWithoutChangingFontsOrPolicy() {
        let html = "<meta content=\"img-src * data: cid:\"><div style=\"background-image:url('https://example.com/bg.png')\"></div><style>@font-face{src:url(https://example.com/font.woff)}</style>"
        let result = RemoteImageCache.document(html)
        #expect(result.contains("url('ah-image-https://example.com/bg.png')"))
        #expect(result.contains("src:url(https://example.com/font.woff)"))
        let blocked = html.replacingOccurrences(of: "img-src *", with: "img-src")
        #expect(RemoteImageCache.document(blocked) == blocked)
    }
}
