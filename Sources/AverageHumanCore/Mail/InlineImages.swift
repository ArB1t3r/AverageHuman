import Foundation

/// Stable image placeholders in the editable text; image bytes stay in attachments.
/// MIME output replaces placeholders with cid references, never local file URLs.
public enum InlineImages {
    public static func token(_ attachment: OutgoingAttachment) -> String {
        "[[ah-image:\(attachment.id.uuidString)]]"
    }
    public static func plainText(_ body: String, attachments: [OutgoingAttachment]) -> String {
        attachments.reduce(body) { text, file in
            text.replacingOccurrences(of: token(file), with: "[Image: \(file.filename)]")
        }
    }
    public static func html(_ body: String, attachments: [OutgoingAttachment]) -> String {
        var html = escape(body)
        for file in attachments where file.contentId != nil {
            html = html.replacingOccurrences(of: token(file), with:
                "<img src=\"cid:\(escape(file.contentId!))\" alt=\"\(escape(file.filename))\" style=\"max-width:100%;height:auto\">")
        }
        return html
    }
    public static func isEmbedded(_ file: OutgoingAttachment, in body: String) -> Bool {
        file.contentId != nil && body.contains(token(file))
    }
    public static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    /// Reconstitute CID positions when reopening a Gmail draft, without loading remote HTML.
    public static func editableBody(html: String, fallback: String, attachments: [OutgoingAttachment]) -> String {
        guard attachments.contains(where: { $0.contentId != nil }), !html.isEmpty else { return fallback }
        var result = html
        guard let regex = try? NSRegularExpression(pattern: "<img\\b[^>]*>", options: .caseInsensitive) else { return fallback }
        for match in regex.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            let tag = String(result[range])
            for file in attachments {
                guard let cid = file.contentId,
                      tag.range(of: "src\\s*=\\s*[\"']cid:" + NSRegularExpression.escapedPattern(for: cid) + "[\"']", options: [.regularExpression, .caseInsensitive]) != nil else { continue }
                result.replaceSubrange(range, with: token(file)); break
            }
        }
        return MIMEParser.plainText(fromHTML: result)
    }
}
