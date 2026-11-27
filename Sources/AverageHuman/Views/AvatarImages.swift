import AppKit
import ImageIO
import AverageHumanCore

/// Bounded local thumbnails. Disk access and bitmap decoding never run in a View body.
@MainActor
final class AvatarImages: ObservableObject {
    static let shared = AvatarImages()
    private var store: AvatarStore?
    private let images: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 16 * 1024 * 1024
        cache.countLimit = 1000
        return cache
    }()
    private var missing: [String: Date] = [:]
    private var pending: [String: Task<NSImage?, Never>] = [:]
    @Published private(set) var version = 0

    func loaded(_ store: AvatarStore, updated: Set<String>) {
        let first = self.store == nil
        self.store = store
        for email in updated {
            let key = email.lowercased()
            images.removeObject(forKey: key as NSString)
            missing[key] = nil
        }
        if first || !updated.isEmpty { version += 1 }
    }

    func image(for email: String) async -> NSImage? {
        if let photo = await cached(email.lowercased()) { return photo }
        guard !Task.isCancelled, UserDefaults.standard.bool(forKey: BrandLogos.enabledKey), let domain = BrandLogos.domain(of: email) else { return nil }
        return await cached(BrandLogos.key(for: domain))
    }

    func brandLogosChanged() { version += 1 }

    private func cached(_ key: String) async -> NSImage? {
        if let image = images.object(forKey: key as NSString) { return image }
        guard let store else { return nil }
        if let date = missing[key], Date().timeIntervalSince(date) < 60 { return nil }
        if let task = pending[key] { return await task.value }
        let revision = version
        let task = Task.detached(priority: .utility) { () -> NSImage? in
            guard let data = store.image(for: key) else { return nil }
            if let source = CGImageSourceCreateWithData(data as CFData, nil),
               let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 128
               ] as CFDictionary), image.width >= 8, image.height >= 8 {
                return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
            }
            // Preserve SVG logos when ImageIO has no bitmap decoder for them.
            guard let image = NSImage(data: data), Self.isRealImage(image) else { return nil }
            return image
        }
        pending[key] = task
        let result = await task.value
        pending[key] = nil
        guard revision == version else { return await cached(key) }
        if let result { images.setObject(result, forKey: key as NSString, cost: 128 * 128 * 4) }
        else {
            if missing.count >= 1000 { missing = missing.filter { Date().timeIntervalSince($0.value) < 60 }; if missing.count >= 1000 { missing.removeAll() } }
            missing[key] = Date()
        }
        return result
    }

    nonisolated static func isRealImage(_ image: NSImage) -> Bool {
        guard image.isValid, image.size.width >= 8, image.size.height >= 8 else { return false }
        return image.representations.contains { ($0.pixelsWide >= 8 && $0.pixelsHigh >= 8) || $0.pixelsWide == 0 }
    }
}
