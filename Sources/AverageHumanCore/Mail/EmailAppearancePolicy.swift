import Foundation

/// Conservative structural decision, computed once with prepared message HTML.
/// Branded table/card layouts keep their palette; ordinary correspondence adapts.
/// No sender names, invoice keywords, network calls or model inference are involved.
public enum EmailAppearancePolicy {
    private static let tables = try! NSRegularExpression(pattern: #"(?i)<table\b"#)
    // Inspect actual layout elements, not media-query viewport widths or image sizes.
    private static let layoutTags = try! NSRegularExpression(pattern: #"(?is)<(?:table|td|div)\b[^>]*>"#)
    private static let width = try! NSRegularExpression(pattern: #"(?i)(?:(?<![\w-])(?:max-)?width\s*:\s*(?:[3-9][0-9]{2}|1[0-2][0-9]{2})px|\bwidth\s*=\s*[\"']?(?:[3-9][0-9]{2}|1[0-2][0-9]{2})(?:[\"'\s>]))"#)
    private static let legacyCanvas = try! NSRegularExpression(pattern: #"(?i)\s(?:bgcolor|background)\s*="#)
    private static let background = try! NSRegularExpression(pattern: #"(?i)(?:bgcolor\s*=|background(?:-color)?\s*:)"#)
    private static let cards = try! NSRegularExpression(pattern: #"(?i)(?:border-radius\s*:\s*(?:[6-9]|[1-9][0-9])px|box-shadow\s*:)"#)

    public static func preservesOriginal(_ html: String) -> Bool {
        guard !html.isEmpty else { return false }
        // Bound work even on unusually large emails; the result is cached by the reader.
        let sample = String(html.prefix(160_000))
        let range = NSRange(sample.startIndex..., in: sample)
        var hasFixedLayout = false
        var hasLegacyCanvas = false
        layoutTags.enumerateMatches(in: sample, range: range) { match, _, _ in
            guard let match else { return }
            if width.firstMatch(in: sample, range: match.range) != nil { hasFixedLayout = true }
            if legacyCanvas.firstMatch(in: sample, range: match.range) != nil { hasLegacyCanvas = true }
        }
        guard hasFixedLayout,
              background.firstMatch(in: sample, range: range) != nil else { return false }
        let tableCount = tables.numberOfMatches(in: sample, range: range)
        let cardCount = cards.numberOfMatches(in: sample, range: range)
        // Older transactional templates use explicit table canvases rather than rounded cards.
        return tableCount >= 6 || (tableCount >= 2 && cardCount >= 2)
            || (tableCount >= 3 && hasLegacyCanvas)
    }
}
