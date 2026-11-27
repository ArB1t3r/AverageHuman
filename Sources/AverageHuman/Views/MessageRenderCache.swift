import Foundation
import AverageHumanCore

/// Small metadata cache for the image policy control. Prepared HTML lives in PreparedEmailCache.
///
/// A message's body never changes once it's stored, so its account and id are enough to key it.
@MainActor
enum MessageRenderCache {
    private final class Box<Value> {
        let value: Value
        init(_ value: Value) { self.value = value }
    }

    private static let remoteContent: NSCache<NSString, Box<Bool>> = {
        let cache = NSCache<NSString, Box<Bool>>()
        cache.countLimit = 1000
        return cache
    }()

    static func containsRemoteContent(_ message: MailMessage) -> Bool {
        let key = "\(message.account)/\(message.id)" as NSString
        if let cached = remoteContent.object(forKey: key) { return cached.value }
        let result = EmailHTML.containsRemoteContent(message.bodyHTML)
        remoteContent.setObject(Box(result), forKey: key)
        return result
    }
}
