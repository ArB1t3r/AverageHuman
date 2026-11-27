import Foundation
import CryptoKit

/// Encrypted iCloud configuration, partitioned by Google email. Pairing keys stay local.
@MainActor public final class AccountConfigurationSync {
    public nonisolated static let ownerKey = "iCloudSync.owner"
    public private(set) var busy = false
    private let cloud: ConfigurationCloudStore
    public init(cloud: ConfigurationCloudStore? = nil) { self.cloud = cloud ?? CloudKitConfigurationStore() }

    public func pairingCode(account: String, secrets: SecretStore) throws -> String? {
        try secrets.lookup("iCloudSync.key." + account.lowercased())?.base64EncodedString()
    }

    public func sync(account: String, repo: MailRepository, defaults: UserDefaults, secrets: SecretStore,
                     pairingCode: String? = nil, initialize: Bool = false) async throws {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let account = account.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !account.isEmpty else { throw WritingError.message("Choose a Google account first.") }
        let identity = try await cloud.identity()
        let identityName = "iCloudSync.identity." + account
        let previousIdentity = defaults.string(forKey: identityName)
        guard previousIdentity == nil || previousIdentity == identity else {
            throw WritingError.message("The iCloud account has changed. Switch back to the Apple Account used to set up sync; local settings have been preserved.")
        }
        let keyName = "iCloudSync.key." + account
        let stateName = "iCloudSync.state." + account
        let device = defaults.string(forKey: "accountSync.device") ?? UUID().uuidString
        defaults.set(device, forKey: "accountSync.device")
        let localBefore = try ConfigurationSnapshot.capture(repo: repo, defaults: defaults, secrets: secrets, account: account)
        var remote = try await cloud.fetch(account: account)
        let supplied = pairingCode?.trimmingCharacters(in: .whitespacesAndNewlines)
        let key: Data
        if let supplied, !supplied.isEmpty {
            guard let parsed = Data(base64Encoded: supplied), parsed.count == 32 else { throw WritingError.message("Invalid pairing code.") }
            key = parsed
        } else if let saved = try secrets.lookup(keyName) { key = saved }
        else if remote.payload == nil && initialize {
            key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        } else { throw WritingError.message("Enter the pairing code from a device using the same Apple Account and Google email, or set up sync on your first device.") }

        var baseline = ConfigurationDocument()
        if let saved = try secrets.lookup(stateName) { baseline = try .decrypt(saved, key: key, account: account) }
        var merged = baseline
        if let data = remote.payload { try merged.merge(.decrypt(data, key: key, account: account)) }
        // First connection imports remote values rather than publishing a fresh install's defaults.
        // On subsequent rounds only actual local changes get a new clock.
        let clock = max(Int64(Date().timeIntervalSince1970 * 1000), (merged.fields.values.map(\.clock).max() ?? 0) + 1)
        let supported = Set(["splits", "signature"] + ConfigurationSnapshot.preferenceKeys.map { "pref:" + $0 }
                            + ConfigurationSnapshot.secretKeys.map { "secret:" + $0 }
                            + localBefore.keys.filter { $0.hasPrefix("tags:") || $0.hasPrefix("reminder:") || $0.hasPrefix("mail:") }
                            + merged.fields.keys.filter { $0.hasPrefix("reminder:") })
        for name in supported {
            let current = localBefore[name]
            if initialize {
                // Explicitly choosing this device makes its full settings authoritative,
                // including absent values that must clear defaults on a new device.
                merged.fields[name] = .init(value: current, clock: clock, writer: device)
            } else if let previous = baseline.fields[name] {
                if previous.value != current { merged.fields[name] = .init(value: current, clock: clock, writer: device) }
            } else if merged.fields[name] == nil, let current {
                merged.fields[name] = .init(value: current, clock: clock, writer: device)
            }
        }
        // Edits made while network requests were in flight take precedence over the downloaded version.
        let localAfter = try ConfigurationSnapshot.capture(repo: repo, defaults: defaults, secrets: secrets, account: account)
        for name in supported where localAfter[name] != localBefore[name] {
            merged.fields[name] = .init(value: localAfter[name], clock: clock + 1, writer: device)
        }
        // Keep the key and identity even if the connection drops after the server commits.
        try secrets.set(key, for: keyName)
        defaults.set(identity, forKey: identityName)
        var sealed = Data()
        for attempt in 0..<4 {
            guard try await cloud.identity() == identity else {
                throw WritingError.message("The iCloud account changed during sync. Try again after switching back.")
            }
            sealed = try merged.encrypted(key: key, account: account)
            do {
                // Read-only pulls must not churn the change tag or race another device.
                if let payload = remote.payload, try ConfigurationDocument.decrypt(payload, key: key, account: account) == merged { break }
                try await cloud.save(sealed, account: account, revision: remote.revision)
                break
            } catch ConfigurationCloudError.conflict {
                guard attempt < 3 else { throw WritingError.message("Settings changed on another device. Sync will retry; local changes are safe.") }
                remote = try await cloud.fetch(account: account)
                if let data = remote.payload { try merged.merge(.decrypt(data, key: key, account: account)) }
            }
        }
        // A second guard protects edits made during upload as well; they publish next round.
        let latest = try ConfigurationSnapshot.capture(repo: repo, defaults: defaults, secrets: secrets, account: account)
        let applicable = merged.fields.filter { latest[$0.key] == localAfter[$0.key] && $0.value.value != latest[$0.key] }
        try ConfigurationSnapshot.apply(applicable, repo: repo, defaults: defaults, secrets: secrets, account: account)
        try secrets.set(sealed, for: stateName)
        defaults.set(account, forKey: Self.ownerKey)
    }
}
