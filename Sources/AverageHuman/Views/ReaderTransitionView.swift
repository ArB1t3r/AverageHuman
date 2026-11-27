import AverageHumanCore
import SwiftUI
import WebKit
import os

/// Retains a bounded working set of complete readers for visible rows and navigation.
struct ReaderTransitionView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var viewport: ReaderViewport
    let thread: ThreadSummary
    let messages: [MailMessage]
    @AppStorage("privacy.blockRemoteContent") private var blockRemote = true
    @AppStorage("privacy.preloadRemoteContent") private var preloadRemote = false
    @AppStorage(ImageSenders.storageKey) private var allowedImages = ""
    @AppStorage("privacy.blockedImageSenders") private var blockedImages = ""
    private struct Page: Identifiable {
        let id: UUID
        var thread: ThreadSummary
        var messages: [MailMessage]
        var opened: Bool
        var expandedBodyCost: Int
        var ready = false
        var invalidated = false
        var recoveryStarted: TimeInterval?
        var used = ProcessInfo.processInfo.systemUptime
    }
    @State private var pages: [Page] = []
    @State private var handoff = ReaderHandoff()
    @State private var recovery = ReaderRecovery()
    @State private var diagnosticSession = UUID()
    @State private var networkGate: WKContentRuleList?
    private static let logger = Logger(subsystem: "app.averagehuman.mail", category: "ReaderLatency")

    private static let recoveryLogger = Logger(subsystem: "app.averagehuman.mail", category: "ReaderRecovery")

    private var isReading: Bool { store.openThread != nil }
    private var candidates: [ThreadSummary] {
        let selected = store.threads.firstIndex { $0.id == (isReading ? thread.id : store.selectedID) } ?? 0
        let visible = store.threads.indices.filter { viewport.visible.contains(store.threads[$0].id) }
        return ReaderPoolPolicy.candidates(count: store.threads.count, selected: selected, visible: visible, reading: isReading).map { store.threads[$0] }
    }
    private var policyKey: String {
        "\(preloadRemote)|\(blockRemote)|\(allowedImages)|\(blockedImages)|" + store.remoteContentAllowed.sorted().joined(separator: ",")
    }
    private var prewarmKey: String {
        let targets = candidates.map { $0.id + ":" + $0.latestMessageId }.joined(separator: "|")
        return "\(isReading)|\(thread.id)|\(targets)|\(policyKey)|\(pages.first(where: { $0.id == handoff.visible })?.ready ?? false)"
    }
    var body: some View {
        ZStack {
            ForEach(pages) { page in
                let visible = page.id == handoff.visible
                let current = page.thread.id == thread.id
                Group {
                    if page.invalidated {
                        VStack(spacing: 12) {
                            Text("The email renderer stopped.").font(.headline)
                            Text("Your email is still saved locally.").foregroundStyle(.secondary)
                            Button("Reload email") { replaceInvalidated(page.id, trigger: "manual") }.buttonStyle(.bordered)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ReaderView(thread: page.thread, messages: page.messages,
                                   isPresented: visible && current && isReading,
                                   onReady: { becameReady(page.id) },
                                   onInvalidated: { rendererInvalidated(page.id, failure: $0) },
                                   speculative: !page.opened, networkGate: networkGate)
                    }
                }
                    .opacity(visible ? 1 : 0)
                    .allowsHitTesting(visible && current && isReading)
                    .accessibilityHidden(!visible || !current || !isReading)
                    .zIndex(visible ? 1 : 0)
            }
        }
        .transaction { $0.animation = nil }
        .onAppear { stage() }
        .task {
            networkGate = await ReaderNetworkGate.rule()
            if !isReading { stage() }
        }
        .onChange(of: isReading) { stage() }
        .onChange(of: thread.id) { stage() }
        .onChange(of: messages) { updateMessages() }
        .onChange(of: policyKey) {
            // Discard speculative network work immediately when the policy changes.
            pages.removeAll { !$0.opened || !handoff.retains($0.id) }
            if !isReading { handoff = ReaderHandoff() }
            stage()
        }
        .task(id: prewarmKey) { await prewarm() }
        .onDisappear { store.readerDisplayedID = nil }
    }
    private func stage() {
        guard isReading || (networkGate != nil && WarmReaderPolicy.eligible(messages, allowRemoteResources: preloadRemote)) else { return }
        if let index = pages.firstIndex(where: {
            $0.thread.id == thread.id && WarmReaderPolicy.sameBodies($0.messages, messages)
        }) {
            if pages[index].invalidated, isReading {
                let id = pages[index].id
                if recovery.shouldRecoverAutomatically(pages[index].thread.id) {
                    handoff.stage(id)
                    replaceInvalidated(id, trigger: "selected")
                } else {
                    handoff.stage(id)
                    _ = handoff.ready(id)
                }
                return
            }
            pages[index].used = ProcessInfo.processInfo.systemUptime
            pages[index].thread = thread
            pages[index].messages = messages
            pages[index].opened = pages[index].opened || isReading
            let id = pages[index].id
            handoff.stage(id)
            if pages[index].ready { commit(id, warm: true) }
            return
        }
        let page = Page(id: UUID(), thread: thread, messages: messages, opened: isReading, expandedBodyCost: ReaderPoolPolicy.expandedCount(messages))
        handoff.stage(page.id)
        pages.append(page)
        trimPool()
    }
    private func rendererInvalidated(_ id: UUID, failure: ReaderFailure) {
        guard let index = pages.firstIndex(where: { $0.id == id }), !pages[index].invalidated else { return }
        let page = pages[index]
        pages[index].ready = false
        pages[index].invalidated = true
        // Only random, session-local surface IDs and numeric metadata are logged. Never
        // include thread/account IDs, addresses, subjects, HTML, URLs or error descriptions.
        Self.recoveryLogger.error("event=invalidated session=\(diagnosticSession.uuidString, privacy: .public) surface=\(id.uuidString, privacy: .public) kind=\(failure.kind.rawValue, privacy: .public) code=\(failure.code, privacy: .public) ready=\(page.ready, privacy: .public) visible=\(id == handoff.visible && isReading, privacy: .public) pool=\(pages.count, privacy: .public) bodies=\(page.expandedBodyCost, privacy: .public) source_bytes=\(ReaderPoolPolicy.sourceBytes(page.messages), privacy: .public)")
        if isReading && page.thread.id == thread.id {
            if recovery.shouldRecoverAutomatically(page.thread.id) {
                replaceInvalidated(id, trigger: "automatic")
            } else {
                Self.recoveryLogger.error("event=recovery_suppressed session=\(diagnosticSession.uuidString, privacy: .public) surface=\(id.uuidString, privacy: .public)")
                if id == handoff.target { _ = handoff.ready(id) }
            }
        } else {
            Self.recoveryLogger.notice("event=recovery_deferred session=\(diagnosticSession.uuidString, privacy: .public) surface=\(id.uuidString, privacy: .public)")
        }
    }
    private func replaceInvalidated(_ id: UUID, trigger: String) {
        guard let page = pages.first(where: { $0.id == id }), page.invalidated else { return }
        let replacement = Page(id: UUID(), thread: page.thread, messages: page.messages,
                               opened: isReading, expandedBodyCost: page.expandedBodyCost,
                               recoveryStarted: ProcessInfo.processInfo.systemUptime)
        Self.recoveryLogger.notice("event=recovery_started session=\(diagnosticSession.uuidString, privacy: .public) previous=\(id.uuidString, privacy: .public) surface=\(replacement.id.uuidString, privacy: .public) trigger=\(trigger, privacy: .public)")
        pages.removeAll { $0.id == id }
        pages.append(replacement)
        handoff.replace(id, with: replacement.id)
    }
    private func updateMessages() {
        guard let index = pages.firstIndex(where: { $0.id == handoff.target && $0.thread.id == thread.id }) else { return }
        if !WarmReaderPolicy.sameBodies(pages[index].messages, messages) { pages[index].ready = false }
        pages[index].expandedBodyCost = max(pages[index].expandedBodyCost, ReaderPoolPolicy.expandedCount(messages))
        pages[index].messages = messages
        pages[index].thread = thread
    }
    private func becameReady(_ id: UUID) {
        guard let index = pages.firstIndex(where: { $0.id == id }), !pages[index].ready, !pages[index].invalidated else { return }
        pages[index].ready = true
        recovery.didBecomeReady(pages[index].thread.id)
        if let started = pages[index].recoveryStarted {
            let elapsed = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
            Self.recoveryLogger.notice("event=recovery_succeeded session=\(diagnosticSession.uuidString, privacy: .public) surface=\(id.uuidString, privacy: .public) elapsed_ms=\(elapsed, privacy: .public)")
            pages[index].recoveryStarted = nil
        }
        if !pages[index].opened { Self.logger.notice("speculative_reader_ready reading=\(isReading, privacy: .public)") }
        if id == handoff.target { commit(id, warm: false) }
    }
    private func commit(_ id: UUID, warm: Bool) {
        guard let page = pages.first(where: { $0.id == id }), page.thread.id == thread.id else { return }
        guard handoff.ready(id) else { return }
        trimPool()
        guard isReading else { return }
        store.readerDisplayedID = page.thread.id
        let milliseconds = (ProcessInfo.processInfo.systemUptime - store.readerNavigationStart) * 1000
        Self.logger.notice("handoff_ms=\(milliseconds, privacy: .public) warm=\(warm, privacy: .public)")
    }
    private func trimPool() {
        let priority = candidates.map(\.id)
        let sorted = pages.sorted { lhs, rhs in
            let leftPinned = handoff.retains(lhs.id), rightPinned = handoff.retains(rhs.id)
            if leftPinned != rightPinned { return leftPinned }
            let l = priority.firstIndex(of: lhs.thread.id) ?? Int.max
            let r = priority.firstIndex(of: rhs.thread.id) ?? Int.max
            return l == r ? lhs.used > rhs.used : l < r
        }
        var keep: Set<UUID> = [], bytes = 0, bodies = 0
        for page in sorted {
            let cost = ReaderPoolPolicy.sourceBytes(page.messages)
            let expanded = page.expandedBodyCost
            if handoff.retains(page.id) || (keep.count < ReaderPoolPolicy.pageLimit && bytes + cost <= ReaderPoolPolicy.sourceByteLimit && bodies + expanded <= ReaderPoolPolicy.expandedBodyLimit) {
                keep.insert(page.id); bytes += cost; bodies += expanded
            }
        }
        pages.removeAll { !keep.contains($0.id) }
    }
    private func prewarm() async {
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        if isReading && !pages.contains(where: { $0.id == handoff.visible && $0.ready }) { return }
        do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
        guard let gate = await ReaderNetworkGate.rule(), !Task.isCancelled else { return }
        networkGate = gate
        let targets = candidates
        let loader = store.readerLoader
        for target in targets {
            guard !Task.isCancelled else { return }
            if pages.contains(where: { $0.thread.id == target.id }) { continue }
            let candidate = await loader.warm(ThreadKey(account: target.account, threadId: target.threadId))
            guard !Task.isCancelled else { return }
            guard WarmReaderPolicy.eligible(candidate, allowRemoteResources: preloadRemote) else {
                let text = candidate.map(\.bodyHTML).joined()
                let link = text.range(of: #"(?i)<link\b"#, options: .regularExpression) != nil
                let font = text.range(of: #"(?i)@font-face"#, options: .regularExpression) != nil
                let imported = text.range(of: #"(?i)@import"#, options: .regularExpression) != nil
                Self.logger.notice("pool_skip count=\(candidate.count) bytes=\(ReaderPoolPolicy.sourceBytes(candidate)) link=\(link) font=\(font) import=\(imported)")
                continue
            }
            let page = Page(id: UUID(), thread: target, messages: candidate, opened: false, expandedBodyCost: ReaderPoolPolicy.expandedCount(candidate))
            pages.append(page)
            trimPool()
            guard pages.contains(where: { $0.id == page.id }) else { continue }
            // One renderer at a time: do not launch a dozen WebKit layouts into the UI frame together.
            for _ in 0..<75 {
                guard !Task.isCancelled else { return }
                if pages.first(where: { $0.id == page.id })?.ready != false { break }
                do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
            }
        }
    }
}
