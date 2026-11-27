import Foundation

/// Local, conservative query-parameter removal. It never requests a redirect destination.
public struct LinkTrackingCleaner {
    public static let preferenceKey = "privacy.cleanLinkTracking"
    private struct Rules: Decodable { let rules: [String]; let exceptions: [String] }
    private let parameters: [NSRegularExpression]
    private let exceptions: [NSRegularExpression]

    public init(ruleData: Data) throws {
        let rules = try JSONDecoder().decode(Rules.self, from: ruleData)
        parameters = try rules.rules.map { try NSRegularExpression(pattern: "^(?:" + $0 + ")$", options: .caseInsensitive) }
        exceptions = try rules.exceptions.map { try NSRegularExpression(pattern: $0, options: .caseInsensitive) }
    }

    private static let bundled: LinkTrackingCleaner? = {
        guard let url = Bundle.main.url(forResource: "rules", withExtension: "json", subdirectory: "LinkCleaning"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? LinkTrackingCleaner(ruleData: data)
    }()

    public static func destination(for url: URL, defaults: UserDefaults = .standard) -> URL {
        guard defaults.bool(forKey: preferenceKey) else { return url }
        return bundled?.clean(url) ?? url
    }

    public func clean(_ url: URL) -> URL {
        guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              url.host != nil, url.user == nil, url.password == nil else { return url }
        let original = url.absoluteString
        guard original.utf16.count <= 32768 else { return url }
        guard !exceptions.contains(where: { $0.firstMatch(in: original, range: NSRange(original.startIndex..., in: original)) != nil }) else { return url }
        let fragmentIndex = original.firstIndex(of: "#") ?? original.endIndex
        let beforeFragment = original[..<fragmentIndex]
        guard let question = beforeFragment.firstIndex(of: "?") else { return url }
        let query = beforeFragment[beforeFragment.index(after: question)...]
        let parts = query.components(separatedBy: "&")
        let names = parts.map { part in
            String(part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).first ?? "").removingPercentEncoding?.lowercased() ?? ""
        }
        // These values may authenticate an action, sign the complete URL, or encode an opaque destination.
        let protected: Set<String> = ["sig", "signature", "token", "access_token", "id_token", "auth", "authorization", "key", "api_key", "apikey", "code", "state", "expires", "expiry", "policy", "hmac", "hash", "jwt", "samlrequest", "samlresponse", "relaystate", "upn", "url", "target", "redirect", "redirect_uri", "redirect_url", "destination", "dest", "u"]
        guard !names.contains(where: { protected.contains($0) || $0.hasPrefix("x-amz-") || $0.hasPrefix("x-goog-") || $0.hasSuffix("token") || $0.hasSuffix("signature") }) else { return url }
        let path = url.path.lowercased()
        guard !["unsubscribe", "optout", "opt-out", "login", "log-in", "signin", "sign-in", "oauth", "authorize", "reset", "verify", "confirm", "activate"].contains(where: path.contains) else { return url }
        let host = url.host!.lowercased()
        guard !["accounts.", "login.", "auth.", "sso."].contains(where: host.hasPrefix) else { return url }
        let kept = zip(parts, names).filter { _, name in
            !parameters.contains { $0.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil }
        }.map(\.0)
        guard kept.count != parts.count else { return url }
        // Do not reserialize URLComponents: retained bytes, ordering, duplicates, '+' and fragments must survive.
        let result = String(beforeFragment[..<question]) + (kept.isEmpty ? "" : "?" + kept.joined(separator: "&")) + original[fragmentIndex...]
        return URL(string: result) ?? url
    }
}
