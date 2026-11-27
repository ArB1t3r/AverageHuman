import Foundation
import CloudKit
import CryptoKit

/// Opaque revision data carries CloudKit's change tag for conditional writes.
public struct ConfigurationCloudRecord: Sendable {
    public let payload: Data?
    public let revision: Data?
    public init(payload: Data?, revision: Data? = nil) { self.payload = payload; self.revision = revision }
}
public enum ConfigurationCloudError: Error { case conflict }
@MainActor public protocol ConfigurationCloudStore {
    func identity() async throws -> String
    func fetch(account: String) async throws -> ConfigurationCloudRecord
    func save(_ payload: Data, account: String, revision: Data?) async throws
}

/// Private database: both Apple account and normalized Google email define the namespace.
@MainActor public final class CloudKitConfigurationStore: ConfigurationCloudStore {
    public static let containerIdentifier = "iCloud.app.averagehuman"
    public init() {}
    private func container() throws -> CKContainer {
        // Prevent CloudKit's entitlement exception in unsigned tools / unprovisioned builds.
        guard Bundle.main.object(forInfoDictionaryKey: "AverageHumanCloudKitEnabled") as? Bool == true else {
            throw WritingError.message("iCloud sync is unavailable in this build. Install a build provisioned for iCloud; your local settings are safe.")
        }
        return CKContainer(identifier: Self.containerIdentifier)
    }
    public static func recordName(account: String) -> String {
        "configuration-v2-" + SHA256.hash(data: Data(account.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().utf8))
            .map { String(format: "%02x", $0) }.joined()
    }
    public func identity() async throws -> String {
        let container = try container()
        guard try await container.accountStatus() == .available else {
            throw WritingError.message("Sign in to iCloud in system Settings to sync configuration. Your local changes will be kept.")
        }
        return try await container.userRecordID().recordName
    }
    public func fetch(account: String) async throws -> ConfigurationCloudRecord {
        let db = try container().privateCloudDatabase
        do {
            let record = try await db.record(for: CKRecord.ID(recordName: Self.recordName(account: account)))
            guard let asset = record["payload"] as? CKAsset, let url = asset.fileURL else {
                throw WritingError.message("The iCloud configuration is incomplete. Your local settings have not been changed.")
            }
            let coder = NSKeyedArchiver(requiringSecureCoding: true)
            record.encodeSystemFields(with: coder); coder.finishEncoding()
            return .init(payload: try Data(contentsOf: url), revision: coder.encodedData)
        } catch let error as CKError where error.code == .unknownItem {
            return .init(payload: nil)
        }
    }
    public func save(_ payload: Data, account: String, revision: Data?) async throws {
        let record: CKRecord
        if let revision {
            let decoder = try NSKeyedUnarchiver(forReadingFrom: revision)
            decoder.requiresSecureCoding = true
            defer { decoder.finishDecoding() }
            guard let restored = CKRecord(coder: decoder) else { throw CocoaError(.coderReadCorrupt) }
            record = restored
        } else {
            record = CKRecord(recordType: "AccountConfiguration", recordID: .init(recordName: Self.recordName(account: account)))
        }
        guard record.recordID.recordName == Self.recordName(account: account) else { throw CocoaError(.coderReadCorrupt) }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bin")
        try payload.write(to: temporary, options: [.atomic])
        defer { try? FileManager.default.removeItem(at: temporary) }
        record["payload"] = CKAsset(fileURL: temporary)
        do {
            let result = try await container().privateCloudDatabase.modifyRecords(saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: false)
            guard let saved = result.saveResults[record.recordID] else { throw CocoaError(.fileWriteUnknown) }
            _ = try saved.get()
        } catch {
            if Self.isConflict(error) { throw ConfigurationCloudError.conflict }
            throw error
        }
    }
    static func isConflict(_ error: Error) -> Bool {
        let value = error as NSError
        if value.domain == CKErrorDomain && value.code == CKError.serverRecordChanged.rawValue { return true }
        if let partial = value.userInfo[CKPartialErrorsByItemIDKey] as? [AnyHashable: Error],
           partial.values.contains(where: { isConflict($0) }) { return true }
        if let underlying = value.userInfo[NSUnderlyingErrorKey] as? Error { return isConflict(underlying) }
        return false
    }

}
