import Foundation

/// Only the reader pool observes scrolling; row visibility is not global application state.
@MainActor
final class ReaderViewport: ObservableObject {
    @Published private(set) var visible: Set<String> = []
    private var pending: Set<String> = []
    private var scheduled = false
    func setVisible(_ id: String, _ visible: Bool) {
        if visible { pending.insert(id) } else { pending.remove(id) }
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduled = false
            if self.visible != self.pending { self.visible = self.pending }
        }
    }
}
