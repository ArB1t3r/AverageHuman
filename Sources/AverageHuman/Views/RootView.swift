import AverageHumanCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    @AppStorage("ui.appearance") private var appearance = "dark"

    var body: some View {
        Group {
            if store.onboardingStep != .done {
                OnboardingView()
                    .transition(.opacity)
            } else {
                // Mailbox navigation lives in the top bar; the list runs edge to edge.
                HStack(spacing: 0) {
                    ZStack {
                        if store.showCalendar {
                            CalendarDayView(model: store.calendar)
                                .transition(.opacity)
                        } else {
                            if let thread = store.openThread ?? store.readerPreview?.thread {
                                ReaderTransitionView(viewport: store.readerViewport, thread: thread,
                                    messages: store.openThread != nil ? store.openMessages : (store.readerPreview?.messages ?? []))
                                    .opacity(store.openThread != nil && store.readerDisplayedID != nil ? 1 : 0)
                                    .allowsHitTesting(store.openThread != nil)
                                    .accessibilityHidden(store.openThread == nil)
                            }
                            if store.openThread == nil || store.readerDisplayedID == nil {
                                ThreadListView()
                                    .allowsHitTesting(store.openThread == nil)
                            }
                        }
                    }
                    .animation(nil, value: store.openThread?.id)
                    .animation(.snappy(duration: 0.18), value: store.showCalendar)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
                    if store.showRecentOpens {
                        Divider()
                        RecentOpensView(feed: store.tracking).frame(width: 300).padding(.top, 40)
                    } else if store.showContactPane, !store.showCalendar, (!store.searchMode || store.openThread != nil), let thread = store.currentThread {
                        Divider()
                        ContactPaneView(thread: thread, override: store.contactPaneOverride)
                            .frame(width: 280).padding(.top, 40)
                    }
                }
                .ignoresSafeArea(edges: .top)
            }
        }
        .overlay {
            if store.showPalette {
                CommandPaletteView()
                    .transition(.opacity)
            }
        }
        .overlay {
            if let thread = store.reminderTarget {
                ReminderPickerView(thread: thread)
                    .transition(.opacity)
            }
        }
        .overlay {
            if store.showAgenda {
                AgendaView(model: store.calendar)
                    .transition(.opacity)
            }
        }
        .overlay {
            if store.showHelp {
                ShortcutHelpView()
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = store.toast {
                ToastView(toast: toast) { store.undo() }
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.15), value: store.showPalette)
        .animation(.snappy(duration: 0.15), value: store.showHelp)
        .animation(.snappy(duration: 0.15), value: store.showAgenda)
        .animation(.snappy(duration: 0.15), value: store.reminderTarget?.id)
        .sheet(item: $store.draft) { draft in
            ComposeView(draft: draft)
        }
        .background(WindowReader { store.attach(to: $0) })
        .preferredColorScheme(appearance == "system" ? nil : appearance == "dark" ? .dark : .light)
        .tint(Theme.accent)
        .onAppear {
            store.openSettingsHandler = { openSettings() }
            store.openMainWindowHandler = { openWindow(id: "main") }
            store.start()
        }
        .onOpenURL { store.handle($0) }
    }
}
