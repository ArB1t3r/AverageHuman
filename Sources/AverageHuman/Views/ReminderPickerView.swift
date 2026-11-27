import AverageHumanCore
import SwiftUI

/// H: when should AverageHuman remind you about this conversation? Pick a usual time or type one ("fri 2pm", "3d").
struct ReminderPickerView: View {
    @EnvironmentObject private var store: AppStore
    let thread: ThreadSummary

    @State private var text = ""
    @State private var suggestions: [ReminderSuggestion] = []
    @State private var highlighted = 0
    @State private var now = Date()
    @FocusState private var focused: Bool
    /// When it opened. A pointer resting where the list appears reports a hover right away; that isn't a choice,
    /// and following it would make Return pick whatever row happened to be under the pointer.
    @State private var openedAt = Date()

    private struct Choice: Identifiable {
        var id: String { title + "|" + detail }
        var title: String
        var detail: String
        var completion: String?
        var action: () -> Void
    }

    /// The reminder already waiting on this conversation, if any.
    @State private var pending: Reminder?

    private var choices: [Choice] {
        var choices: [Choice] = []
        let typed = text.trimmingCharacters(in: .whitespaces)
        for suggestion in suggestions {
            choices.append(Choice(title: suggestion.title, detail: suggestion.detail, completion: suggestion.completion) {
                store.remind(thread, at: suggestion.date ?? .distantFuture, ifNoReply: false, someday: suggestion.date == nil)
            })
        }
        if typed.isEmpty, let pending {
            choices.append(Choice(
                title: "Return to Inbox",
                detail: (pending.kind == .remind || pending.kind == .snooze) ? "" : "Stop waiting for a reply",
                completion: nil
            ) { [store, thread] in store.removeReminder(thread) })
        }
        return choices
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.18)
                .ignoresSafeArea()
                .onTapGesture { close() }

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "clock").foregroundStyle(.secondary)
                    Text("Return to Important").font(.system(size: 14)).foregroundStyle(.secondary)
                    Spacer()
                }.padding(.horizontal, 28).frame(height: 50)
                Divider().opacity(0.4).padding(.horizontal, 28)
                HStack(spacing: 16) {
                    TextField("Try: 8 am, 3 days, nov 5", text: $text)
                        .textFieldStyle(.plain)
                        .font(.system(size: 20, design: .monospaced))
                        .focused($focused)
                        .onSubmit(run)
                        .onKeyPress(.tab) { complete(); return .handled }
                        .onKeyPress(.downArrow) { step(1); return .handled }
                        .onKeyPress(.upArrow) { step(-1); return .handled }
                        .onKeyPress(.escape) {
                            if text.isEmpty { close() } else { text = "" }
                            return .handled
                        }
                }
                .padding(.horizontal, 28).frame(height: 74)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.accent).frame(width: 3, height: 32) }

                VStack(alignment: .leading, spacing: 1) {
                    if choices.isEmpty {
                        Text("No matching time. Try “tomorrow 9am” or “nov 5 14:30”.")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .padding(.horizontal, 28).padding(.vertical, 18)
                    }
                    ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                        Button { highlighted = index; run() } label: {
                            row(choice, isHighlighted: index == highlighted)
                        }.buttonStyle(.plain)
                            .onHover { if $0, Date().timeIntervalSince(openedAt) > 0.4 { highlighted = index } }
                    }
                }
                .padding(.bottom, 8)
                HStack {
                    Text("↑↓ select · Tab complete · ↵ schedule")
                    Spacer()
                    Text(TimeZone.current.identifier)
                }.font(.system(size: 10)).foregroundStyle(.tertiary)
                    .padding(.horizontal, 28).padding(.bottom, 12)
            }
            .frame(width: 620)
            .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.1)))
            .shadow(color: .black.opacity(0.25), radius: 40, y: 18)

        }
        .onAppear {
            openedAt = Date()
            now = Date()
            suggestions = ReminderTime.suggestions(text, now: now)
            pending = store.repo.reminder(account: thread.account, threadId: thread.threadId).flatMap { $0.isPending ? $0 : nil }
            DispatchQueue.main.async { focused = true }
        }
        .onChange(of: text) {
            now = Date()
            suggestions = ReminderTime.suggestions(text, now: now)
            highlighted = 0
        }
    }

    private func row(_ choice: Choice, isHighlighted: Bool) -> some View {
        HStack(spacing: 12) {
            Text(choice.title)
                .font(.system(size: 14, design: .monospaced))
                .lineLimit(1)
            Spacer()
            Text(choice.detail)
                .font(.system(size: 12.5).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 28)
        .frame(height: 48)
        .background(
            Rectangle().fill(isHighlighted ? Color.primary.opacity(0.10) : .clear)
        )
        .contentShape(Rectangle())
    }

    private func step(_ delta: Int) {
        let count = choices.count
        guard count > 0 else { return }
        highlighted = (highlighted + delta + count) % count
    }

    private func complete() {
        guard choices.indices.contains(highlighted), let completion = choices[highlighted].completion else { return }
        text = completion
    }

    private func run() {
        let choices = choices
        guard choices.indices.contains(highlighted) else { return }
        close()
        choices[highlighted].action()
    }

    private func close() {
        focused = false
        store.mainWindow?.makeFirstResponder(nil)
        store.reminderTarget = nil
    }
}
