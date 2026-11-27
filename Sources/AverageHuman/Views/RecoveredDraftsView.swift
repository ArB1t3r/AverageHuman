import AverageHumanCore
import SwiftUI

struct RecoveredDraftsView: View {
    @ObservedObject var model: DraftRecoveryModel
    let recover: (RecoverableDraft) -> Void
    let discard: (UUID) -> Void
    @State private var deleting: RecoverableDraft?
    var body: some View {
        if !model.drafts.isEmpty {
            HStack {
                Menu {
                    ForEach(model.drafts) { item in
                        Button(item.draft.subject.isEmpty ? "Untitled message" : item.draft.subject) { recover(item) }
                        Text(item.reason)
                        Button("Discard recovery copy", role: .destructive) { deleting = item }
                        Divider()
                    }
                } label: { Label("Recovered drafts (\(model.drafts.count))", systemImage: "doc.badge.clock") }
                .menuStyle(.borderlessButton).fixedSize()
                Text("Review before retrying interrupted sends.").font(.caption).foregroundStyle(.secondary)
                Spacer()
            }.padding(.horizontal, 24).padding(.vertical, 8)
            .confirmationDialog("Discard this recovered draft?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("Discard", role: .destructive) { if let deleting { discard(deleting.id) }; deleting = nil }
            }
        }
    }
}
