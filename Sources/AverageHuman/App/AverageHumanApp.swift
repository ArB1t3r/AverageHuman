import AppKit
import AverageHumanCore
import SwiftUI

@main
struct AverageHumanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore.live()

    init() {
        // Command-line values like the "3" in `--open 3` would otherwise be treated as files to open, and an app
        // launched to open files doesn't show its window.
        // Only ever registered, never saved: a saved copy of this key makes macOS's file picker service drop its
        // connection to AverageHuman, so attaching files silently fails. Clear one if an earlier build or `defaults write` left it.
        // App-scoped preference: narrow native overlay scrollbars, visible while scrolling.
        // Does not change the user's system-wide scrollbar setting.
        UserDefaults.standard.set("WhenScrolling", forKey: "AppleShowScrollBars")
        UserDefaults.standard.removeObject(forKey: "NSTreatUnknownArgumentsAsOpen")
        UserDefaults.standard.register(defaults: ["NSTreatUnknownArgumentsAsOpen": false, "privacy.blockRemoteContent": true])
    }

    var body: some Scene {
        Window("AverageHuman", id: "main") {
            RootView()
                .environmentObject(store)
                // Demo mode keeps its settings in a separate suite, so it never changes your real ones.
                .defaultAppStorage(store.defaults)
                .frame(minWidth: 860, minHeight: 540)
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unifiedCompact)
        .defaultSize(width: 1140, height: 720)
        // Always open the inbox at launch. Otherwise quitting with the window closed brings AverageHuman back with
        // no window, and nothing for the Dock icon to reopen.
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.presented)
        .commands { AverageHumanCommands(store: store) }

        MenuBarExtra {
            Button("Open AverageHuman") { store.showMainWindow() }
            Button("New Message") {
                store.showMainWindow()
                store.compose()
            }
            Button("Sync Now") { store.syncNow() }
            Divider()
            SettingsLink()
            Divider()
            Button("Quit AverageHuman") { NSApp.terminate(nil) }
        } label: {
            Image(nsImage: MenuBarBrand.image)
                .accessibilityLabel("AverageHuman")
        }

        Settings {
            SettingsView()
                .environmentObject(store)
                // Demo mode keeps its settings in a separate suite, so it never changes your real ones.
                .defaultAppStorage(store.defaults)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Held for the life of the app so App Nap doesn't stall the sync timer while the window is hidden.
    private var syncActivity: NSObjectProtocol?

    /// Set before launch finishes, so clicking a reminder that launched AverageHuman still opens it.
    func applicationWillFinishLaunching(_ notification: Notification) {
        ReminderNotifier.shared.install()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Lets `swift run` behave like a normal app with a Dock icon and menu bar.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        syncActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "Keeping mail in sync"
        )
        // The window normally starts the store when it appears. If it hasn't appeared after a moment, start syncing
        // anyway: a mail app has to sync with no window open. (Starting before the window exists stops SwiftUI showing it.)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { AppStore.current?.start() }
    }

    /// Files written for Quick Look and dragging are copies of your mail; don't leave them behind.
    func applicationWillTerminate(_ notification: Notification) {
        AttachmentFiles.clearTemporaryFiles()
    }

    /// A mail app keeps syncing with its window closed. Quit with ⌘Q.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    /// Clicking the Dock icon with no window open brings the inbox back. SwiftUI doesn't reopen a closed
    /// `Window` scene on its own, so ask it to through the `openWindow` action the root view handed over.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows {
            MainActor.assumeIsolated { AppStore.current?.showMainWindow() }
        }
        return true
    }
}

struct AverageHumanCommands: Commands {
    @ObservedObject var store: AppStore

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Message") { store.compose() }
                .keyboardShortcut("n")
        }
        CommandMenu("Mail") {
            Button("Command Palette…") { store.openPalette() }
                .keyboardShortcut("k")
            Button("Search") { store.focusSearch() }
                .keyboardShortcut("f")
            Button("Sync Now") { store.syncNow() }
                .keyboardShortcut("r")
            Divider()
            Button("All Accounts") { store.setScope(nil) }
                .keyboardShortcut("0")
            ForEach(Array(store.accounts.prefix(9).enumerated()), id: \.element.email) { index, account in
                Button(account.email) { store.setScope(account.email) }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
            }
            Divider()
            Button("Keyboard Shortcuts") { store.showHelp = true }
                .keyboardShortcut("/")
        }
    }
}

/// The red close control hides the inbox; it does not dismiss the app's owning scene.
/// Preserve SwiftUI's other window delegate callbacks (resize, full screen, restoration).
@MainActor
final class BackgroundWindowDelegate: NSObject, NSWindowDelegate {
    private weak var original: (any NSWindowDelegate)?
    init(forwarding original: (any NSWindowDelegate)?) { self.original = original }
    @objc func hideWindow(_ sender: NSButton) { sender.window?.orderOut(nil) }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }
    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || (original?.responds(to: selector) ?? false)
    }
    override func forwardingTarget(for selector: Selector!) -> Any? {
        original?.responds(to: selector) == true ? original : super.forwardingTarget(for: selector)
    }
}


/// The app icon's extended-crossbar A, without its tile or color at menu-bar scale.
/// Cache a vector template so AppKit handles Retina rendering and menu-bar contrast.
@MainActor
private enum MenuBarBrand {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let mark = NSBezierPath()
            mark.move(to: NSPoint(x: 2, y: 3))
            mark.line(to: NSPoint(x: 8.3, y: 15))
            mark.line(to: NSPoint(x: 14.6, y: 3))
            mark.lineWidth = 1.95
            mark.lineCapStyle = .round
            mark.lineJoinStyle = .round
            NSColor.black.setStroke()
            mark.stroke()
            let crossbar = NSBezierPath()
            crossbar.move(to: NSPoint(x: 4.85, y: 6.15))
            crossbar.line(to: NSPoint(x: 16.4, y: 6.15))
            crossbar.lineWidth = 1.8
            crossbar.lineCapStyle = .round
            crossbar.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "AverageHuman"
        return image
    }()
}
