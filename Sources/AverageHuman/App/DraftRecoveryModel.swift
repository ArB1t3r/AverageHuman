import Foundation
import AverageHumanCore

@MainActor
final class DraftRecoveryModel: ObservableObject {
    @Published private(set) var drafts: [RecoverableDraft] = []
    private var revision = 0
    private let repo: MailRepository
    init(repo: MailRepository) { self.repo = repo }
    func load() async throws {
        let repo = repo, version = revision
        let loaded = try await Task.detached { try repo.recoveryDrafts() }.value
        if version == revision { drafts = loaded }
    }
    func preserve(_ draft: Draft, reason: String, visible: Bool = true) async throws {
        revision += 1
        let value = RecoverableDraft(draft: draft, reason: reason), repo = repo
        try await Task.detached { try repo.saveRecoveryDraft(value) }.value
        drafts.removeAll { $0.id == draft.id }
        if visible { drafts.insert(value, at: 0) }
    }
    func remove(_ id: UUID) async throws {
        revision += 1
        let repo = repo
        try await Task.detached { try repo.removeRecoveryDraft(id) }.value
        drafts.removeAll { $0.id == id }
    }
}
