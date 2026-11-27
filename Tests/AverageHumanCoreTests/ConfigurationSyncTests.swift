import Foundation
import Testing
import CloudKit
@testable import AverageHumanCore

struct ConfigurationSyncTests {
    @Test @MainActor func newDeviceImportsRemoteInsteadOfPublishingDefaults() async throws {
        let key = Data(repeating: 3, count: 32)
        var remote = ConfigurationDocument()
        remote.fields["splits"] = .init(value: try JSONEncoder().encode([Tag(name: "VIP", description: "Saved", colorIndex: 1, isSplit: true)]), clock: 100, writer: "mac")
        remote.fields["secret:writing.apiKey"] = .init(value: Data("remote-key".utf8), clock: 100, writer: "mac")
        let transport = ConfigurationTestCloud(encrypted: try remote.encrypted(key: key, account: "me@example.com"))
        let coordinator = AccountConfigurationSync(cloud: transport)
        let repo = try makeRepository(); let secrets = MemorySecretStore()
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        try await coordinator.sync(account: "me@example.com", repo: repo, defaults: defaults, secrets: secrets,
                                   pairingCode: key.base64EncodedString())
        #expect(repo.tags().map(\.name) == ["VIP"])
        #expect(secrets.string(for: "writing.apiKey") == "remote-key")
        #expect(defaults.string(forKey: AccountConfigurationSync.ownerKey) == "me@example.com")
        #expect(transport.uploads == 0)
    }

    @Test @MainActor func wrongPairingCodeDoesNotUploadOrOverwriteLocalSettings() async throws {
        let key = Data(repeating: 3, count: 32)
        let transport = ConfigurationTestCloud(encrypted: try ConfigurationDocument().encrypted(key: key, account: "me@example.com"))
        let coordinator = AccountConfigurationSync(cloud: transport)
        let repo = try makeRepository(); let secrets = MemorySecretStore()
        let original = repo.tags()
        do {
            try await coordinator.sync(account: "me@example.com", repo: repo, defaults: UserDefaults(suiteName: UUID().uuidString)!,
                secrets: secrets, pairingCode: Data(repeating: 4, count: 32).base64EncodedString())
            Issue.record("Expected decryption failure")
        } catch { }
        #expect(repo.tags() == original)
        #expect(transport.uploads == 0)
        #expect(secrets.data(for: "iCloudSync.key.me@example.com") == nil)
    }
    @Test @MainActor func conflictingCloudWriteMergesBothDevices() async throws {
        let key = Data(repeating: 6, count: 32)
        var other = ConfigurationDocument()
        other.fields["secret:writing.apiKey"] = .init(value: Data("remote-key".utf8), clock: 1, writer: "phone")
        let cloud = ConfigurationTestCloud()
        cloud.conflictPayload = try other.encrypted(key: key, account: "me@example.com")
        let repo = try makeRepository(); let secrets = MemorySecretStore()
        try repo.saveTags([Tag(name: "Local split", description: "", colorIndex: 0, isSplit: true)])
        try await AccountConfigurationSync(cloud: cloud).sync(account: "ME@example.com", repo: repo,
            defaults: UserDefaults(suiteName: UUID().uuidString)!, secrets: secrets, pairingCode: key.base64EncodedString())
        let result = try ConfigurationDocument.decrypt(cloud.encrypted!, key: key, account: "me@example.com")
        #expect(result.fields["splits"] != nil)
        #expect(result.fields["secret:writing.apiKey"]?.value == Data("remote-key".utf8))
        #expect(secrets.string(for: "writing.apiKey") == "remote-key")
        #expect(cloud.accounts.allSatisfy { $0 == "me@example.com" })
    }

    @Test @MainActor func offlineUploadPreservesLocalEditsAndRetries() async throws {
        let cloud = ConfigurationTestCloud(); cloud.failUpload = true
        let sync = AccountConfigurationSync(cloud: cloud)
        let repo = try makeRepository(); let secrets = MemorySecretStore()
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set("offline-model", forKey: "writing.model")
        do {
            try await sync.sync(account: "me@example.com", repo: repo, defaults: defaults, secrets: secrets, initialize: true)
            Issue.record("Expected offline error")
        } catch { }
        #expect(defaults.string(forKey: "writing.model") == "offline-model")
        #expect(cloud.uploads == 0)
        #expect(try sync.pairingCode(account: "me@example.com", secrets: secrets) != nil)
        cloud.failUpload = false
        try await sync.sync(account: "me@example.com", repo: repo, defaults: defaults, secrets: secrets, initialize: true)
        #expect(cloud.uploads == 1)
        cloud.owner = "different-apple-account"
        do {
            try await sync.sync(account: "me@example.com", repo: repo, defaults: defaults, secrets: secrets)
            Issue.record("Should not upload configuration to a changed Apple Account")
        } catch { }
        #expect(cloud.uploads == 1)
    }

    @Test @MainActor func emailPartitionDoesNotExposeAddress() {
        let name = CloudKitConfigurationStore.recordName(account: " Me@Example.com ")
        #expect(name == CloudKitConfigurationStore.recordName(account: "me@example.com"))
        #expect(name != CloudKitConfigurationStore.recordName(account: "other@example.com"))
        #expect(!name.contains("example"))
        #expect(!GoogleOAuth.scopes.contains(where: { $0.contains("drive") }))
    }

    @Test @MainActor func authoritativeSetupClearsOtherDeviceDefaults() async throws {
        let cloud = ConfigurationTestCloud()
        let macRepo = try makeRepository(); let phoneRepo = try makeRepository()
        let macSecrets = MemorySecretStore(); let phoneSecrets = MemorySecretStore()
        let macDefaults = UserDefaults(suiteName: UUID().uuidString)!
        let phoneDefaults = UserDefaults(suiteName: UUID().uuidString)!
        try macRepo.saveTags([Tag(name: "Calendar", description: "Meetings", colorIndex: 2, isSplit: true)])
        macDefaults.set(["tag:Calendar", "builtin:other"], forKey: "ui.splitOrder")
        phoneDefaults.set("phone-model", forKey: "writing.model")
        try phoneSecrets.setString("phone-only-key", for: "writing.apiKey")
        let source = AccountConfigurationSync(cloud: cloud)
        try await source.sync(account: "me@example.com", repo: macRepo, defaults: macDefaults, secrets: macSecrets, initialize: true)
        let code = try source.pairingCode(account: "me@example.com", secrets: macSecrets)
        try await AccountConfigurationSync(cloud: cloud).sync(account: "me@example.com", repo: phoneRepo,
            defaults: phoneDefaults, secrets: phoneSecrets, pairingCode: code)
        #expect(phoneRepo.tags() == macRepo.tags())
        #expect(phoneDefaults.stringArray(forKey: "ui.splitOrder") == macDefaults.stringArray(forKey: "ui.splitOrder"))
        #expect(phoneDefaults.object(forKey: "writing.model") == nil)
        #expect(phoneSecrets.string(for: "writing.apiKey") == nil)
    }

    @Test @MainActor func classificationsSurviveImportBeforeMailAndHydrateGaps() async throws {
        let source = try makeRepository(); let phone = try makeRepository()
        try source.addAccount(email: "me@example.com", name: "Me")
        try phone.addAccount(email: "me@example.com", name: "Me")
        try source.saveTags([Tag(name: "Calendar", description: "Meetings", colorIndex: 2, isSplit: true)])
        try source.upsert([.fixture(id: "meeting"), .fixture(id: "other"), .fixture(id: "deleted"),
            .fixture(id: "reply", thread: "meeting", labels: [SystemLabel.sent])])
        try source.setAutoTags(["Calendar"], account: "me@example.com", messageId: "meeting")
        try source.setAutoTags([], account: "me@example.com", messageId: "other")
        try source.setAutoTags([], account: "me@example.com", messageId: "deleted")
        let returned = Reminder(account: "me@example.com", threadId: "other", kind: .remind,
            due: Date(timeIntervalSince1970: 100), wokeAt: Date(timeIntervalSince1970: 101))
        try source.setReminder(returned)
        let cloud = ConfigurationTestCloud()
        let sourceSync = AccountConfigurationSync(cloud: cloud)
        let phoneSync = AccountConfigurationSync(cloud: cloud)
        let sourceSecrets = MemorySecretStore(); let phoneSecrets = MemorySecretStore()
        let sourceDefaults = UserDefaults(suiteName: UUID().uuidString)!
        let phoneDefaults = UserDefaults(suiteName: UUID().uuidString)!
        try await sourceSync.sync(account: "me@example.com", repo: source, defaults: sourceDefaults, secrets: sourceSecrets, initialize: true)
        try await phoneSync.sync(account: "me@example.com", repo: phone, defaults: phoneDefaults, secrets: phoneSecrets,
            pairingCode: sourceSync.pairingCode(account: "me@example.com", secrets: sourceSecrets))
        let imports = cloud.uploads
        // Empty assignments remain present even before the corresponding Gmail message arrives.
        try await phoneSync.sync(account: "me@example.com", repo: phone, defaults: phoneDefaults, secrets: phoneSecrets)
        #expect(cloud.uploads == imports)
        let gmail = FakeGmail(messages: [gmailMessage(id: "meeting"), gmailMessage(id: "other"),
            gmailMessage(id: "reply", thread: "meeting", labels: [SystemLabel.sent])])
        let engine = SyncEngine(repo: phone, makeService: { _ in gmail })
        try await engine.loadClassifiedMail("me@example.com")
        #expect(phone.tags(account: "me@example.com", messageId: "meeting") == ["Calendar"])
        #expect(phone.untaggedCount() == 0)
        #expect(phone.reminder(account: "me@example.com", threadId: "other") == returned)
        #expect(phone.messageIds(account: "me@example.com") == ["meeting", "other", "reply"])
        #expect(phone.threadMessages(account: "me@example.com", threadId: "meeting").count == 2)
        #expect(try phone.db.query("SELECT unavailable FROM synced_classifications WHERE message_id='deleted'").first?.int("unavailable") == 1)
        try await phoneSync.sync(account: "me@example.com", repo: phone, defaults: phoneDefaults, secrets: phoneSecrets)
        #expect(cloud.uploads == imports)
        // A later removal on Mac clears the phone's existing split membership.
        try source.removeReminder(account: "me@example.com", threadId: "other")
        try source.setAutoTags([], account: "me@example.com", messageId: "meeting")
        try await sourceSync.sync(account: "me@example.com", repo: source, defaults: sourceDefaults, secrets: sourceSecrets)
        try await phoneSync.sync(account: "me@example.com", repo: phone, defaults: phoneDefaults, secrets: phoneSecrets)
        #expect(phone.tags(account: "me@example.com", messageId: "meeting").isEmpty)
        #expect(phone.reminder(account: "me@example.com", threadId: "other") == nil)
    }

    @Test @MainActor func unchangedPullDoesNotRewriteCloudRecord() async throws {
        let cloud = ConfigurationTestCloud(); let repo = try makeRepository()
        let defaults = UserDefaults(suiteName: UUID().uuidString)!; let secrets = MemorySecretStore()
        let sync = AccountConfigurationSync(cloud: cloud)
        try await sync.sync(account: "me@example.com", repo: repo, defaults: defaults, secrets: secrets, initialize: true)
        #expect(cloud.uploads == 1)
        try await sync.sync(account: "me@example.com", repo: repo, defaults: defaults, secrets: secrets)
        #expect(cloud.uploads == 1)
    }
    @Test @MainActor func partialCloudKitConflictIsRetriable() {
        let conflict = NSError(domain: CKErrorDomain, code: CKError.serverRecordChanged.rawValue)
        let partial = NSError(domain: CKErrorDomain, code: CKError.partialFailure.rawValue,
            userInfo: [CKPartialErrorsByItemIDKey: ["record": conflict]])
        #expect(CloudKitConfigurationStore.isConflict(partial))
        #expect(!CloudKitConfigurationStore.isConflict(URLError(.notConnectedToInternet)))
    }

    @Test func mergePreservesIndependentEditsAndDeletion() throws {
        var mac = ConfigurationDocument(); var phone = ConfigurationDocument()
        mac.fields["splits"] = .init(value: Data("VIP".utf8), clock: 2, writer: "mac")
        mac.fields["secret:writing.apiKey"] = .init(value: Data("old".utf8), clock: 1, writer: "mac")
        phone.fields["pref:writing.model"] = .init(value: Data("new-model".utf8), clock: 3, writer: "phone")
        phone.fields["secret:writing.apiKey"] = .init(value: nil, clock: 4, writer: "phone")
        var first = mac; try first.merge(phone)
        var second = phone; try second.merge(mac)
        #expect(first == second)
        #expect(first.fields["splits"]?.value == Data("VIP".utf8))
        #expect(first.fields["secret:writing.apiKey"]?.value == nil)
        #expect(first.fields["pref:writing.model"] != nil)
    }

    @Test func encryptionRejectsWrongAccountKeyAndTampering() throws {
        let key = Data(repeating: 7, count: 32)
        var document = ConfigurationDocument()
        document.fields["secret:writing.apiKey"] = .init(value: Data("private-api-key".utf8), clock: 1, writer: "mac")
        let encrypted = try document.encrypted(key: key, account: "me@example.com")
        #expect(encrypted.range(of: Data("private-api-key".utf8)) == nil)
        #expect(try ConfigurationDocument.decrypt(encrypted, key: key, account: "me@example.com") == document)
        #expect(throws: (any Error).self) { try ConfigurationDocument.decrypt(encrypted, key: key, account: "other@example.com") }
        #expect(throws: (any Error).self) { try ConfigurationDocument.decrypt(encrypted, key: Data(repeating: 8, count: 32), account: "me@example.com") }
        var changed = encrypted; changed[changed.count - 1] ^= 1
        #expect(throws: (any Error).self) { try ConfigurationDocument.decrypt(changed, key: key, account: "me@example.com") }
    }

    @Test func snapshotTransfersSplitsKeysAndAssignmentsWithoutOAuth() throws {
        let source = try makeRepository(); let destination = try makeRepository()
        let sourceDefaults = UserDefaults(suiteName: UUID().uuidString)!
        let destinationDefaults = UserDefaults(suiteName: UUID().uuidString)!
        let sourceSecrets = MemorySecretStore(); let destinationSecrets = MemorySecretStore()
        try source.saveTags([Tag(name: "VIP", description: "People", colorIndex: 2, isSplit: true)])
        try source.setAutoTags(["VIP"], account: "me@example.com", messageId: "m1")
        sourceDefaults.set(["tag:VIP", "builtin:other"], forKey: "ui.splitOrder")
        sourceDefaults.set("test-model", forKey: "writing.model")
        try sourceSecrets.setString("secret-key", for: "writing.apiKey")
        try sourceSecrets.setString("never-upload", for: "token:me@example.com")
        let snapshot = try ConfigurationSnapshot.capture(repo: source, defaults: sourceDefaults, secrets: sourceSecrets, account: "me@example.com")
        #expect(!snapshot.keys.contains(where: { $0.contains("token:") }))
        let fields = snapshot.mapValues { ConfigurationDocument.Entry(value: $0, clock: 1, writer: "mac") }
        try ConfigurationSnapshot.apply(fields, repo: destination, defaults: destinationDefaults, secrets: destinationSecrets, account: "me@example.com")
        #expect(destination.tags().map(\.name) == ["VIP"])
        #expect(destination.tags(account: "me@example.com", messageId: "m1") == ["VIP"])
        #expect(destinationDefaults.string(forKey: "writing.model") == "test-model")
        #expect(destinationSecrets.string(for: "writing.apiKey") == "secret-key")
        #expect(destinationSecrets.string(for: "token:me@example.com") == nil)
    }
}

@MainActor private final class ConfigurationTestCloud: ConfigurationCloudStore {
    var encrypted: Data?
    var uploads = 0
    var owner = "apple-user"
    var failUpload = false
    var conflictPayload: Data?
    var accounts: [String] = []
    init(encrypted: Data? = nil) { self.encrypted = encrypted }
    func identity() async throws -> String { owner }
    func fetch(account: String) async throws -> ConfigurationCloudRecord {
        accounts.append(account)
        return .init(payload: encrypted)
    }
    func save(_ payload: Data, account: String, revision: Data?) async throws {
        if failUpload { throw URLError(.notConnectedToInternet) }
        if let conflictPayload {
            encrypted = conflictPayload; self.conflictPayload = nil
            throw ConfigurationCloudError.conflict
        }
        uploads += 1; accounts.append(account)
        #expect(payload.range(of: Data("remote-key".utf8)) == nil)
        encrypted = payload
    }
}
