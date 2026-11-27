import Testing
@testable import AverageHumanCore

struct EmailAppearancePolicyTests {
    @Test func inlineWidthTransactionalTemplateKeepsPalette() {
        let tables = String(repeating: "<table><tr><td>Content</td></tr></table>", count: 6)
        #expect(EmailAppearancePolicy.preservesOriginal("<div style='width:720px;background:white'>" + tables + "</div>"))
    }
    @Test func legacyCanvasDoesNotRequireManyTablesOrRoundedCards() {
        let tables = String(repeating: "<table><tr><td>Content</td></tr></table>", count: 3)
        #expect(EmailAppearancePolicy.preservesOriginal("<div style='width:685px;background:white'><table><td background='gradient.png'>" + tables + "</td></table></div>"))
        #expect(EmailAppearancePolicy.preservesOriginal("<table width='570' bgcolor='white'>" + tables + "</table>"))
    }
    @Test func viewportAndImageWidthsAreNotLayoutEvidence() {
        let tables = String(repeating: "<table><tr><td>Reply</td></tr></table>", count: 8)
        #expect(!EmailAppearancePolicy.preservesOriginal("<style>@media(max-width:600px){body{background:white}}</style><img width='600'>" + tables))
        #expect(!EmailAppearancePolicy.preservesOriginal("<div style='min-width:600px;background:white'>" + tables + "</div>"))
        #expect(!EmailAppearancePolicy.preservesOriginal("<table width='600%' bgcolor='white'>" + tables + "</table>"))
    }
    @Test func correspondenceAdaptsEvenWithWhiteBackgroundAndSignature() {
        #expect(!EmailAppearancePolicy.preservesOriginal("<body style='background:white'><p>Long personal correspondence</p><table width='600'><tr><td><img src='signature.png'></td></tr></table></body>"))
        #expect(!EmailAppearancePolicy.preservesOriginal(""))
    }
    @Test func designedReceiptsKeepPalette() {
        let layout = "<div style='max-width: 480px; background:#eee'>" + String(repeating: "<table><tr><td>Item</td></tr></table>", count: 8) + "</div>"
        #expect(EmailAppearancePolicy.preservesOriginal(layout))
        #expect(EmailAppearancePolicy.preservesOriginal(layout.replacingOccurrences(of: "#eee", with: "#181818")))
    }
    @Test func simpleTablesDoNotAutomaticallyMeanBrandedEmail() {
        #expect(!EmailAppearancePolicy.preservesOriginal("<body bgcolor='white'>" + String(repeating: "<table><tr><td>Reply</td></tr></table>", count: 8)))
        #expect(!EmailAppearancePolicy.preservesOriginal("<div style='max-width:600px;background:white'><p>Just a letter</p></div>"))
    }
    @Test func cardBasedTemplatesKeepPalette() {
        let card = "<table style='border-radius:12px'><tr><td>Card</td></tr></table>"
        #expect(EmailAppearancePolicy.preservesOriginal("<div style='max-width:600px;background:#fafafa'>" + card + card + "</div>"))
    }
}
