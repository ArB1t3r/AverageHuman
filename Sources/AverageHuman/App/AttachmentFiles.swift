import AppKit
import AverageHumanCore
import UniformTypeIdentifiers

/// One attachment and the message it came with.
struct AttachmentRef: Hashable, Identifiable, Sendable {
    var attachment: Attachment
    var account: String
    var messageId: String

    var id: String { "\(account)/\(messageId)/\(attachment.partId)" }
}

/// Opens, previews and saves attachments.
///
/// Bytes come from Gmail once and are cached encrypted on disk across launches, with a bounded memory tier. Quick Look, Open and
/// drag-and-drop need a real file, so those go to a temporary folder only you can read, emptied at launch and quit.
@MainActor
final class AttachmentFiles {
    typealias Fetch = @Sendable (AttachmentRef) async throws -> Data

    private let fetch: Fetch
    private let cache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.totalCostLimit = 256 * 1024 * 1024
        return cache
    }()
    private var inFlight: [String: Task<Data, Error>] = [:]

    nonisolated static let temporaryRoot = FileManager.default.temporaryDirectory.appendingPathComponent("AverageHuman Attachments", isDirectory: true)

    init(fetch: @escaping Fetch) {
        self.fetch = fetch
    }

    /// The bytes, fetched once however many views ask at the same time.
    func data(_ ref: AttachmentRef) async throws -> Data {
        if let cached = cache.object(forKey: ref.id as NSString) { return cached as Data }
        if let task = inFlight[ref.id] { return try await task.value }
        let fetch = fetch
        let task = Task {
            let id = "attachment-v1:\(ref.messageId):\(ref.attachment.partId):\(ref.attachment.attachmentId ?? "")"
            if let data = await OfflineFileCache.shared.read(account: ref.account, id: id) { return data }
            let data = try await fetch(ref)
            await OfflineFileCache.shared.write(data, account: ref.account, id: id)
            return data
        }
        inFlight[ref.id] = task
        defer { inFlight[ref.id] = nil }
        let data = try await task.value
        cache.setObject(data as NSData, forKey: ref.id as NSString, cost: data.count)
        return data
    }

    /// Used by speculative CID images: encrypted disk/memory only, never Gmail.
    func cachedDataOnly(_ ref: AttachmentRef) async -> Data? {
        if let data = cachedData(ref) { return data }
        let id = "attachment-v1:\(ref.messageId):\(ref.attachment.partId):\(ref.attachment.attachmentId ?? "")"
        return await OfflineFileCache.shared.read(account: ref.account, id: id)
    }

    /// Already fetched this session, so showing it costs nothing.
    func cachedData(_ ref: AttachmentRef) -> Data? {
        cache.object(forKey: ref.id as NSString) as Data?
    }

    /// The attachment as a file under its own name, for Quick Look, Open and dragging.
    func temporaryFile(_ ref: AttachmentRef) async throws -> URL {
        if let url = await AttachmentIO.shared.existingTemporaryFile(ref) { return url }
        let data = try await data(ref)
        return try await AttachmentIO.shared.temporaryFile(ref, data: data)
    }

    /// Saves without overwriting an existing file. Name allocation and writing are serialized.
    func saveToDownloads(_ refs: [AttachmentRef]) async throws -> [URL] {
        var saved: [URL] = []
        for ref in refs {
            let data = try await data(ref)
            let url = try await AttachmentIO.shared.saveToDownloads(ref, data: data)
            saved.append(url)
            DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"), object: url.path)
        }
        return saved
    }

    /// Asks where to save, then saves there.
    func saveWithPanel(_ ref: AttachmentRef) async throws -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = Self.safeFilename(ref.attachment.filename)
        if let type = UTType(mimeType: ref.attachment.mimeType) { panel.allowedContentTypes = [type] }
        panel.allowsOtherFileTypes = true
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        let bytes = try await data(ref)
        try await AttachmentIO.shared.write(bytes, to: url)
        return url
    }

    static func clearTemporaryFiles() {
        try? FileManager.default.removeItem(at: temporaryRoot)
    }

    /// A file name that can't escape its folder or hide itself.
    nonisolated static func safeFilename(_ name: String) -> String {
        let cleaned = String(name.map { "/:\\".contains($0) || $0.isNewline ? "-" : $0 })
            .trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return cleaned.isEmpty ? "Attachment" : String(cleaned.prefix(200))
    }

    nonisolated static func unusedURL(in folder: URL, for filename: String) -> URL {
        let base = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        var url = folder.appendingPathComponent(filename)
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)")
            number += 1
        }
        return url
    }

    nonisolated static func folderName(for id: String) -> String {
        // Stable per attachment, and free of the slashes in the id.
        var hash: UInt64 = 1469598103934665603
        for byte in id.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return String(hash, radix: 16)
    }
}

extension Attachment {
    /// The Finder icon for this kind of file.
    var icon: NSImage {
        let type = UTType(mimeType: mimeType)
            ?? UTType(filenameExtension: (filename as NSString).pathExtension)
            ?? .data
        return NSWorkspace.shared.icon(for: type)
    }

    var formattedSize: String {
        size > 0 ? ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) : ""
    }
}

extension OutgoingAttachment {
    var icon: NSImage {
        let type = UTType(mimeType: mimeType) ?? UTType(filenameExtension: (filename as NSString).pathExtension) ?? .data
        return NSWorkspace.shared.icon(for: type)
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    /// Reads a file someone picked or dropped.
    static func fromFile(_ url: URL) throws -> OutgoingAttachment {
        let data = try Data(contentsOf: url)
        let type = UTType(filenameExtension: url.pathExtension)
        return OutgoingAttachment(
            filename: url.lastPathComponent,
            mimeType: type?.preferredMIMEType ?? "application/octet-stream",
            data: data
        )
    }
}

/// Filesystem work never runs on the UI actor. Serial execution also prevents two saves
/// from allocating the same Downloads name or racing a temporary-file write.
actor AttachmentIO {
    static let shared = AttachmentIO()

    func existingTemporaryFile(_ ref: AttachmentRef) -> URL? {
        let folder = AttachmentFiles.temporaryRoot.appendingPathComponent(AttachmentFiles.folderName(for: ref.id), isDirectory: true)
        let url = folder.appendingPathComponent(AttachmentFiles.safeFilename(ref.attachment.filename))
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func temporaryFile(_ ref: AttachmentRef, data: Data) throws -> URL {
        let folder = AttachmentFiles.temporaryRoot.appendingPathComponent(AttachmentFiles.folderName(for: ref.id), isDirectory: true)
        let url = folder.appendingPathComponent(AttachmentFiles.safeFilename(ref.attachment.filename))
        if FileManager.default.fileExists(atPath: url.path) { return url }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: AttachmentFiles.temporaryRoot.path)
        try write(data, to: url)
        return url
    }

    func saveToDownloads(_ ref: AttachmentRef, data: Data) throws -> URL {
        let folder = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let url = AttachmentFiles.unusedURL(in: folder, for: AttachmentFiles.safeFilename(ref.attachment.filename))
        try data.write(to: url, options: .withoutOverwriting)
        try AttachmentQuarantine.mark(url)
        return url
    }

    func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try AttachmentQuarantine.mark(url)
    }

    func importFile(_ url: URL, remainingBytes: Int) throws -> OutgoingAttachment {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true else { throw ImportError.notAFile }
        guard let size = info.fileSize, size <= remainingBytes else { throw ImportError.tooLarge }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        // Bound the read as well: the file may grow after the metadata check.
        let data = try handle.read(upToCount: remainingBytes + 1) ?? Data()
        guard data.count <= remainingBytes else { throw ImportError.tooLarge }
        let type = UTType(filenameExtension: url.pathExtension)
        return OutgoingAttachment(filename: url.lastPathComponent, mimeType: type?.preferredMIMEType ?? "application/octet-stream", data: data)
    }

    enum ImportError: LocalizedError {
        case notAFile, tooLarge
        var errorDescription: String? {
            switch self {
            case .notAFile: "Folders can't be attached. Zip it first."
            case .tooLarge: "Attachments are over Gmail’s 25 MB limit."
            }
        }
    }
}
