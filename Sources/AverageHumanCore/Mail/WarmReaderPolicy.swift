import Foundation

public enum WarmReaderPolicy {
    public static let blockRules = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#
    /// Retry only image resources when promoted. Never reload the document or its layout.
    public static let resumeImages = """
    for (const image of document.images) {
      // Leave decoded images and in-flight requests alone. Resetting a pending src
      // cancels WebKit's request; resetting a picture's source can discard its image.
      if (!image.complete || image.naturalWidth > 0) continue;
      const sources = image.parentElement?.tagName === 'PICTURE'
        ? Array.from(image.parentElement.querySelectorAll('source')) : [];
      for (const node of [...sources, image]) {
        for (const name of ['srcset','src']) {
          const value=node.getAttribute(name);
          if(value) { node.removeAttribute(name); node.setAttribute(name,value); }
        }
      }
    }
    """
    public static func eligible(_ messages: [MailMessage], allowRemoteResources: Bool = false) -> Bool {
        guard !messages.isEmpty, messages.count <= 100 else { return false }
        var bytes = 0, expanded = 0
        for (index, message) in messages.enumerated() {
            bytes += message.bodyHTML.utf8.count + message.bodyText.utf8.count
            guard bytes <= 2 * 1024 * 1024 else { return false }
            if index == messages.count - 1 || message.isUnread {
                expanded += 1
                guard expanded <= 8 else { return false }
                // External styles and fonts change layout; background images use the cache-only scheme.
                if !allowRemoteResources && hasExternalLayout(message.bodyHTML) { return false }
            }
        }
        return true
    }
    /// Ignore metadata links and local fonts; neither changes layout when network access is restored.
    /// Unknown CSS imports remain conservative, including relative URLs and escaped declarations.
    static func hasExternalLayout(_ html: String) -> Bool {
        if html.range(of: #"(?i)@import|<(video|audio|iframe)\b"#, options: .regularExpression) != nil { return true }
        let links = try! NSRegularExpression(pattern: #"(?is)<link\b[^>]*>"#)
        let source = html as NSString
        for match in links.matches(in: html, range: NSRange(location: 0, length: source.length)) {
            let tag = source.substring(with: match.range)
            if tag.range(of: #"(?i)\brel\s*=\s*(?:["'][^"']*\bstylesheet\b|stylesheet\b)"#, options: .regularExpression) != nil { return true }
        }
        let fonts = try! NSRegularExpression(pattern: #"(?is)@font-face\s*\{[^}]*\}"#)
        for match in fonts.matches(in: html, range: NSRange(location: 0, length: source.length)) {
            let declaration = source.substring(with: match.range)
            // Only declarations with local() sources are known to be entirely network independent.
            if declaration.range(of: #"(?i)url\s*\(|\\"#, options: .regularExpression) != nil { return true }
            if declaration.range(of: #"(?i)\bsrc\s*:\s*local\s*\("#, options: .regularExpression) == nil { return true }
        }
        return false
    }
    public static func sameBodies(_ lhs: [MailMessage], _ rhs: [MailMessage]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        return zip(lhs, rhs).allSatisfy {
            $0.id == $1.id && $0.account == $1.account && $0.bodyHTML == $1.bodyHTML &&
            $0.bodyText == $1.bodyText && $0.attachments == $1.attachments
        }
    }
}
