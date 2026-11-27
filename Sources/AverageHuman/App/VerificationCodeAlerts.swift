import AppKit
import SwiftUI
import AverageHumanCore

@MainActor
final class VerificationCodeAlerts {
    static let shared = VerificationCodeAlerts()
    static let enabledKey = "notifications.verificationCodes"
    private var epoch = 0
    private var locked = false
    private var latest: [String: Date] = [:]
    private var gate = VerificationAlertGate()
    private var panels: [(key: String, panel: NSPanel)] = []
    private var observers: [NSObjectProtocol] = []
    private init() {
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.dismissAll() }
        })
        observers.append(DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.locked = true; self?.dismissAll() }
        })
        observers.append(DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.locked = false }
        })
    }
    func receive(_ messages: [MailMessage]) {
        guard UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool != false else { return }
        guard !locked else { return }
        for message in messages where gate.accept(message) {
            let generation = epoch
            let key = message.account + "|" + message.fromEmail.lowercased()
            Task {
                let result = await Task.detached(priority: .utility) {
                    VerificationCode.extract(subject: message.subject, body: message.bodyText)
                }.value
                guard let result, !locked, generation == epoch, (latest[key] ?? .distantPast) <= message.date, UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool != false,
                      Date().timeIntervalSince(message.date) <= 300 else { return }
                latest[key] = message.date
                show(code: result.code, sender: message.fromEmail, account: message.account,
                     key: message.account + "|" + message.fromEmail.lowercased(), preview: false)
            }
        }
    }
    func preview() { show(code: "AB3D-7K9P", sender: "demo@example.com", account: "Preview · not a real code", key: "preview", preview: true) }
    func dismissAll() { epoch += 1; for entry in panels { entry.panel.close() }; panels.removeAll() }
    private func dismiss(_ key: String) {
        panels.removeAll { entry in
            guard entry.key == key else { return false }
            entry.panel.close(); return true
        }
        layout()
    }
    private func show(code: String, sender: String, account: String, key: String, preview: Bool) {
        dismiss(key)
        if panels.count >= 3 { let first = panels.removeFirst(); first.panel.close() }
        let panel = VerificationCodePanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = true
        panel.level = .floating; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.title = "Verification code"
        let view = VerificationCodeAlertView(code: code, sender: sender, account: account, preview: preview,
            copy: { [weak self] in
                let board = NSPasteboard.general
                let item = NSPasteboardItem()
                item.setString(code, forType: .string)
                // Declare all representations on one item before writing it atomically.
                // Clipboard tools may honor these concealed/transient conventions.
                item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
                item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
                board.clearContents()
                guard board.writeObjects([item]) else { return }
                let change = board.changeCount
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(60))
                    if board.changeCount == change { board.clearContents() }
                }
                self?.dismiss(key)
            }, close: { [weak self] in self?.dismiss(key) })
        let host = NSHostingView(rootView: view)
        panel.contentView = host; panel.setContentSize(host.fittingSize)
        panels.append((key, panel)); layout(); panel.orderFrontRegardless()
        // An explicit preview is interactive; automatic arrivals never take keyboard focus.
        if preview { panel.makeKey() }
        Task { @MainActor [weak self, weak panel] in
            try? await Task.sleep(for: .seconds(120))
            guard let self, let panel, self.panels.contains(where: { $0.key == key && $0.panel === panel }) else { return }
            self.dismiss(key)
        }
    }
    private func layout() {
        guard let screen = NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        // Leave room for an existing reminder card instead of drawing on top of it.
        var top = min(area.maxY - 12, ReminderAlerts.shared.visiblePanels.map { $0.frame.minY - 10 }.min() ?? area.maxY - 12)
        for entry in panels.reversed() {
            entry.panel.setFrameOrigin(.init(x: area.maxX - entry.panel.frame.width - 12, y: top - entry.panel.frame.height))
            top -= entry.panel.frame.height + 10
        }
    }
}

private final class VerificationCodePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private struct VerificationCodeAlertView: View {
    let code: String
    let sender: String
    let account: String
    let preview: Bool
    let copy: () -> Void
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(preview ? "Verification code preview" : "Verification code", systemImage: "key.fill")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                Spacer()
                Button(action: close) { Image(systemName: "xmark") }.buttonStyle(.quiet).help("Dismiss")
            }
            Text(sender).font(.system(size: 12)).lineLimit(1)
            Text(code).font(.system(size: 32, weight: .semibold, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.6)
            HStack {
                Text(account).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button(action: copy) { Label("Copy", systemImage: "doc.on.doc") }.buttonStyle(.borderedProminent).clickable()
            }
        }
        .padding(18).frame(width: 350)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.12)))
        .padding(1)
    }
}
