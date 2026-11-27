import AppKit
import AverageHumanCore
import SwiftUI
import UniformTypeIdentifiers

struct ComposeView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Draft
    @State private var showCc: Bool
    @State private var confirmDiscard = false
    @State private var showWriting = false
    @State private var aiRunning = false
    @State private var showSignature = false
    @State private var showQuote = false
    @State private var editorContentHeight: CGFloat = 64
    @State private var textSelection: TextSelection?
    @State private var writingRange: NSRange?
    @State private var beforeAI: String?
    @State private var dropTargeted = false
    @State private var choosingFiles = false
    @State private var importingFiles = false
    @State private var importTask: Task<Void, Never>?
    @State private var importGeneration = 0
    @State private var isComposing = true
    /// What the draft looked like when it opened, to tell whether discarding would lose anything.
    private let original: Draft
    @FocusState private var focus: Field?
    @StateObject private var suggestions = RecipientSuggestions()

    private enum Field: Hashable { case to, cc, subject, body }

    init(draft: Draft) {
        _draft = State(initialValue: draft)
        original = draft
        _showCc = State(initialValue: !draft.cc.isEmpty)
    }

    /// Which account sends this. ⌘⇧F moves to the next one.
    private var fromMenu: some View {
        let current = store.accounts.first { $0.email == draft.from }
        return Menu {
            ForEach(store.accounts) { account in
                Button {
                    draft.from = account.email
                } label: {
                    Label { Text(account.email) } icon: { Image(nsImage: AccountDot.menuImage(colorIndex: account.colorIndex)) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text("From").foregroundStyle(.secondary)
                if let current { AccountDot(colorIndex: current.colorIndex) }
                Text(draft.from).foregroundStyle(.primary)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .font(.system(size: 12.5))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.primary.opacity(0.05), in: Capsule())
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .clickable()
        .help("Send from another account (⌘⇧F)")
        .background {
            Button("Next account", action: nextAccount)
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .hidden()
        }
    }

    private func nextAccount() {
        let emails = store.accounts.map(\.email)
        guard emails.count > 1 else { return }
        let index = emails.firstIndex(of: draft.from) ?? -1
        draft.from = emails[(index + 1) % emails.count]
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 14, weight: .semibold))
                Spacer()
                if store.accounts.count > 1 {
                    fromMenu
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 8)

            recipientField("To", text: $draft.to, focus: .to) {
                if !showCc {
                    Button("Cc") { showCc = true; focus = .cc }
                        .buttonStyle(.textLink)
                        .font(.system(size: 12))
                }
            }
            if showCc {
                recipientField("Cc", text: $draft.cc, focus: .cc) { EmptyView() }
            }
            field("Subject", text: $draft.subject, focus: .subject) { EmptyView() }

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ComposeBodyEditor(body: $draft.body, attachments: draft.attachments,
                                      selection: $textSelection, contentHeight: $editorContentHeight,
                                      isFocused: focus == .body, onFocus: { focus = .body },
                                      onFiles: { urls, offset in attach(urls, inlineAt: offset) })
                        .focused($focus, equals: .body)
                        .frame(height: max(showWriting ? 64 : 240, editorContentHeight))
                        .padding(.horizontal, 15).padding(.top, 14).padding(.bottom, 4)
                    if let signature = draft.signature {
                        VStack(alignment: .leading, spacing: 6) {
                            Button { showSignature.toggle() } label: {
                                Label("Signature", systemImage: "ellipsis")
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                            }.buttonStyle(.quiet).help("Show or hide your fixed signature. AI does not edit it.")
                                .contextMenu { Button("Remove signature from this message") { draft.signature = nil } }
                            if showSignature {
                                SignaturePreview(signature: signature)
                            }
                        }.padding(.horizontal, 20).padding(.bottom, 10)
                    }
                    if showWriting {
                        WritingPanel(bodyText: writingBody, subject: draft.subject, quote: draft.quoted,
                                     account: draft.from, threadId: draft.threadId, selection: writingRange,
                                     signature: draft.signature, managedSignature: draft.signature != nil || draft.gmailDraftMessageId == nil,
                                     preview: {
                                         focus = .body
                                         // Apply after TextEditor has reconciled its new string and focus.
                                         DispatchQueue.main.async {
                                             textSelection = TextSelection(range: draft.body.startIndex..<draft.body.endIndex)
                                         }
                                     }, close: { showWriting = false }, running: $aiRunning)
                            .padding(.horizontal, 20).padding(.bottom, 12)
                    }
                }
            }

            if !draft.quoted.isEmpty {
                quotedSection
                if showQuote {
                    ScrollView { Text(draft.quoted).font(.system(size: 12)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 130).padding(.horizontal, 20)
                }
            }
            if !visibleAttachments.isEmpty {
                ScrollView {
                    FlowLayout(spacing: 6) {
                        ForEach(visibleAttachments) { attachment in
                            OutgoingAttachmentChip(attachment: attachment) {
                                draft.attachments.removeAll { $0.id == attachment.id }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 72)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            }

            Label(dropTargeted ? "Drop to attach files" : "Drop files here to attach", systemImage: "paperclip")
                .font(.system(size: 12))
                .foregroundStyle(dropTargeted ? Theme.accent : .secondary)
                .frame(maxWidth: .infinity).frame(height: 38)
                .background(dropTargeted ? Theme.accent.opacity(0.12) : Color.clear)
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(dropTargeted ? Theme.accent : Color.secondary.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [5, 3])) }
                .contentShape(Rectangle())
                .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                    for provider in providers {
                        _ = provider.loadObject(ofClass: URL.self) { url, _ in
                            guard let url else { return }
                            Task { @MainActor in attach([url]) }
                        }
                    }
                    return !providers.isEmpty
                }
                .padding(.horizontal, 20).padding(.bottom, 6)

            if importingFiles {
                ProgressView("Adding attachments…").controlSize(.small)
            }
            if isOverLimit {
                Text("Attachments are over Gmail’s 25 MB limit").font(.system(size: 11.5)).foregroundStyle(.red)
            }
            HStack(spacing: 10) {
                Button {
                    store.send(draft)
                } label: {
                    HStack(spacing: 6) {
                        Text("Send")
                        Text("⌘↵").font(.system(size: 11)).opacity(0.7)
                    }
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.plain)
                .font(.system(size: 12.5, weight: .semibold))
                .padding(.horizontal, 8).frame(height: 28)
                .disabled(!canSend || aiRunning)
                followUpMenu
                Spacer()
                IconButton(systemImage: "sparkles", title: "Write with AI", shortcut: "⌘J", isActive: showWriting, brandedAI: true, tooltipAbove: true) {
                    if !showWriting {
                        beforeAI = draft.body
                        if !draft.attachments.contains(where: { InlineImages.isEmbedded($0, in: draft.body) }),
                           let textSelection, case .selection(let range) = textSelection.indices, !range.isEmpty {
                            writingRange = NSRange(range, in: draft.body)
                        } else { writingRange = nil }
                    }
                    focus = nil; showWriting.toggle()
                }.keyboardShortcut("j", modifiers: .command)
                if let beforeAI, beforeAI != draft.body, !showWriting {
                    IconButton(systemImage: "arrow.uturn.backward", title: "Undo AI rewrite", tooltipAbove: true) {
                        draft.body = beforeAI; self.beforeAI = nil
                    }
                }
                IconButton(systemImage: draft.trackOpens ? "eye.fill" : "eye",
                           title: draft.trackOpens ? "Read tracking on · click to turn off" : "Read tracking off · click to turn on",
                           isActive: draft.trackOpens, tooltipAlignment: .trailing, tooltipAbove: true) { draft.trackOpens.toggle() }
                    .accessibilityValue(draft.trackOpens ? "On" : "Off")
                    .accessibilityHint("Tracks remote image requests; cannot confirm that the recipient read the email.")
                IconButton(systemImage: "paperclip", title: "Attach files", shortcut: "⌘⇧A", tooltipAlignment: .trailing, tooltipAbove: true, action: pickFiles)
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                if draft.gmailDraftMessageId != nil {
                    // A draft from Gmail: closing keeps it in Drafts, with your changes if you want them.
                    IconButton(systemImage: "xmark", title: "Close and keep draft", shortcut: "Esc", tooltipAlignment: .trailing, tooltipAbove: true) {
                        if hasEdits { confirmDiscard = true } else { dismiss() }
                    }
                    .keyboardShortcut(.cancelAction)
                    .help("Close and keep the draft (Esc)")
                    .confirmationDialog("Save your changes to this draft?", isPresented: $confirmDiscard) {
                        Button("Save Draft") { store.saveDraft(draft) }
                        Button("Discard Changes", role: .destructive) { dismiss() }
                        Button("Keep Writing", role: .cancel) {}
                    } message: {
                        Text("The draft stays in Drafts either way.")
                    }
                } else {
                    IconButton(systemImage: "trash", title: "Discard draft", shortcut: "Esc", tooltipAlignment: .trailing, tooltipAbove: true) {
                        if hasEdits { confirmDiscard = true } else { dismiss() }
                    }
                    .keyboardShortcut(.cancelAction)
                    .confirmationDialog("Discard this message?", isPresented: $confirmDiscard) {
                        Button("Discard", role: .destructive) { store.discardRecovery(draft.id); dismiss() }
                        Button("Keep Writing", role: .cancel) {}
                    } message: {
                        Text("What you've written will be lost.")
                    }
                }

            }
            .padding(.leading, 14)
            .padding(.trailing, 20)
            .padding(.vertical, 12)
            .overlay(alignment: .top) { Divider().opacity(0.5) }
        }
        .onChange(of: draft.from) {
            showWriting = false
            beforeAI = nil
            writingRange = nil
            draft = SignaturePreferences.load(account: draft.from, name: store.account(for: draft.from)?.name ?? "", defaults: store.defaults).applying(to: draft)
        }
        .frame(width: 780, height: showWriting ? 740 : 620)
        // Presented from the sheet itself; a modal open panel from inside a sheet can fail to appear.
        .fileImporter(isPresented: $choosingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            attach(urls)
        }
        // `--attach <file>` in demo mode: the same path as choosing a file, so attaching can be checked without clicking.
        .onReceive(NotificationCenter.default.publisher(for: .averagehumanDemoAttach)) { note in
            if let urls = note.object as? [URL] { attach(urls) }
        }
        .task(id: draft.id) {
            for file in draft.attachments where file.contentId != nil {
                guard !Task.isCancelled else { return }
                if case let .gmail(account, messageId, attachment) = file.source,
                   let data = try? await store.attachmentFiles.data(AttachmentRef(attachment: attachment, account: account, messageId: messageId)),
                   !Task.isCancelled, let index = draft.attachments.firstIndex(where: { $0.id == file.id }) {
                    draft.attachments[index].source = .data(data)
                }
            }
        }
        .onAppear {
            isComposing = true
            if draft.from.isEmpty { draft.from = store.accounts.first?.email ?? "" }
            // Start in To until it holds addresses to send to.
            DispatchQueue.main.async { focus = hasRecipients ? .body : .to }
        }
        .onChange(of: showWriting) { _, shown in
            if !shown { DispatchQueue.main.async { focus = .body } }
        }
        .onChange(of: draft.to) { suggest() }
        .onChange(of: draft.cc) { suggest() }
        .onChange(of: focus) { suggest() }
        .onChange(of: store.contactBook) { suggest() }
        .onDisappear { isComposing = false; suggestions.clear(); importTask?.cancel() }
    }

    /// Remind me if nobody replies. ⌘⇧R steps through the choices.
    private var followUpMenu: some View {
        let chosen = ReminderTime.followUpChoices.first { $0.after == draft.followUpAfter }
        return Menu {
            ForEach(ReminderTime.followUpChoices, id: \.title) { choice in
                Toggle(isOn: Binding(get: { draft.followUpAfter == choice.after }, set: { _ in draft.followUpAfter = choice.after })) {
                    Text("If no reply in \(choice.title)")
                }
            }
            if draft.followUpAfter != nil {
                Divider()
                Button("Don't remind me") { draft.followUpAfter = nil }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: chosen == nil ? "bell" : "bell.fill")
                    .font(.system(size: 13, weight: .medium))
                Text(chosen.map { "Remind in " + $0.title } ?? "Remind me")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(chosen == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.accent))
            .padding(.horizontal, chosen == nil ? 0 : 8)
            .frame(minWidth: 30, minHeight: 28)
            .background(chosen == nil ? Color.clear : Theme.accent.opacity(0.1), in: Capsule())
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .clickable()
        .help("Remind me if no reply (⌘⇧R)")
        .background {
            Button("Remind me if no reply", action: cycleFollowUp)
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .hidden()
        }
    }

    private func cycleFollowUp() {
        let choices = ReminderTime.followUpChoices.map(\.after)
        guard let current = draft.followUpAfter, let index = choices.firstIndex(of: current) else {
            draft.followUpAfter = choices.first
            return
        }
        draft.followUpAfter = index + 1 < choices.count ? choices[index + 1] : nil
    }

    private var title: String {
        if draft.inReplyTo != nil { return "Reply" }
        if draft.subject.hasPrefix("Fwd:") { return "Forward" }
        return "New message"
    }

    private var hasEdits: Bool {
        draft.to != original.to || draft.cc != original.cc || draft.subject != original.subject || draft.body != original.body || draft.signature != original.signature
            || draft.attachments.map(\.id) != original.attachments.map(\.id)
    }

    private var canSend: Bool {
        !draft.from.isEmpty && hasRecipients && !isOverLimit && !importingFiles
    }

    private var isOverLimit: Bool {
        draft.attachments.filter { $0.contentId == nil || InlineImages.isEmbedded($0, in: draft.body) }.reduce(0) { $0 + $1.size } > OutgoingAttachment.gmailLimit
    }

    /// Quotes stay outside the AI-editable body and below the fixed signature.
    private var quotedSection: some View {
        Button(action: expandQuote) {
            HStack(spacing: 6) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 28, height: 16)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                Text("\(showQuote ? "Hide" : "Show") \(quotedLabel)")
                    .font(.system(size: 11.5))
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.quiet)
        .clickable()
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func expandQuote() { showQuote.toggle() }

    private var quotedLabel: String {
        draft.inReplyTo == nil ? "forwarded message" : "quoted text"
    }

    private func pickFiles() {
        choosingFiles = true
    }

    /// A text rewrite must not silently discard images. Retain any omitted image after the rewritten text.
    private var writingBody: Binding<String> {
        Binding(get: { InlineImages.plainText(draft.body, attachments: draft.attachments) }, set: { rewritten in
            let images = draft.attachments.filter { InlineImages.isEmbedded($0, in: draft.body) }
            var text = rewritten
            for image in images {
                let token = InlineImages.token(image)
                if let range = text.range(of: "[Image: \(image.filename)]") { text.replaceSubrange(range, with: token) }
                else if !text.contains(token) { text += "\n" + token + "\n" }
            }
            draft.body = text
        })
    }

    private var visibleAttachments: [OutgoingAttachment] {
        draft.attachments.filter { $0.contentId == nil }
    }

    private func attach(_ urls: [URL], inlineAt offset: Int? = nil) {
        let snapshot = draft.body
        let prefix = offset.map { String((snapshot as NSString).substring(to: min($0, snapshot.utf16.count))) }

        let previous = importTask
        importGeneration += 1
        let generation = importGeneration
        importingFiles = true
        importTask = Task {
            await previous?.value
            guard isComposing, !Task.isCancelled else { return }
            var inserted = ""
            for url in urls {
                guard isComposing, !Task.isCancelled else { break }
                do {
                    let remaining = OutgoingAttachment.gmailLimit - draft.attachments.filter { $0.contentId == nil || InlineImages.isEmbedded($0, in: draft.body) }.reduce(0) { $0 + $1.size }
                    var attachment = try await AttachmentIO.shared.importFile(url, remainingBytes: remaining)
                    guard isComposing, !Task.isCancelled else { break }
                    if let prefix, attachment.mimeType.hasPrefix("image/"),
                       let data = attachment.data, NSImage(data: data) != nil {
                        attachment.contentId = "image-\(attachment.id.uuidString)@averagehuman"
                        let token = "\n" + InlineImages.token(attachment) + "\n"
                        let anchor = prefix + inserted
                        // Typing can continue while IO runs; preserve the drop position if the prefix remains.
                        let position = draft.body.hasPrefix(anchor) ? anchor.utf16.count : draft.body.utf16.count
                        let range = Range(NSRange(location: position, length: 0), in: draft.body)!
                        draft.body.replaceSubrange(range, with: token)
                        inserted += token
                    }
                    draft.attachments.append(attachment)
                } catch {
                    if isComposing, !Task.isCancelled { store.showToast("Couldn't attach \(url.lastPathComponent): \(error.localizedDescription)", isError: true) }
                }
            }
            if generation == importGeneration { importingFiles = false }
        }
    }

    private var hasRecipients: Bool {
        let recipients = Addresses.parseList(draft.to)
        return !recipients.isEmpty && recipients.allSatisfy { $0.email.contains("@") }
    }

    /// Suggests people for the address being typed in To or Cc.
    private func suggest() {
        let text: Binding<String>
        switch focus {
        case .to: text = $draft.to
        case .cc: text = $draft.cc
        default: return suggestions.clear()
        }
        suggestions.update(text: text.wrappedValue, book: store.contactBook) { contact in
            text.wrappedValue = Addresses.complete(text.wrappedValue, with: contact.address)
        }
    }

    private func recipientField<Accessory: View>(_ label: String, text: Binding<String>, focus field: Field, @ViewBuilder accessory: () -> Accessory) -> some View {
        self.field(label, text: text, focus: field, accessory: accessory)
            .overlay(alignment: .topLeading) {
                if focus == field, !suggestions.items.isEmpty {
                    RecipientSuggestionList(suggestions: suggestions)
                        .offset(x: 82, y: 34)
                }
            }
            .zIndex(focus == field ? 1 : 0)
    }

    private func field<Accessory: View>(_ label: String, text: Binding<String>, focus field: Field, @ViewBuilder accessory: () -> Accessory) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)
            TextField("", text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .focused($focus, equals: field)
            accessory()
        }
        .padding(.horizontal, 20)
        .frame(height: 36)
        .overlay(alignment: .bottom) { Divider().opacity(0.5).padding(.horizontal, 20) }
    }
}
