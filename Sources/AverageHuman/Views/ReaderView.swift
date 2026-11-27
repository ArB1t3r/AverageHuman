import AverageHumanCore
import QuickLook
import SwiftUI
import WebKit

struct ReaderView: View {
    @EnvironmentObject private var store: AppStore
    let thread: ThreadSummary
    let messages: [MailMessage]
    let isPresented: Bool
    let onReady: () -> Void
    var onInvalidated: (ReaderFailure) -> Void = { _ in }
    var speculative = false
    var networkGate: WKContentRuleList? = nil

    @AppStorage("privacy.blockRemoteContent") private var blockRemoteContent = true
    @AppStorage(ImageSenders.storageKey) private var imageSenders = ""
    @AppStorage("privacy.blockedImageSenders") private var blockedImageSenders = ""
    @State private var imageControlsExpanded = false
    @State private var requiredBodies: Set<String>?
    @State private var readyBodies: Set<String> = []
    private var initialBodies: Set<String> {
        Set(messages.enumerated().filter { $0.offset == messages.count - 1 || $0.element.isUnread }.map { $0.element.id })
    }
    private func bodyReady(_ id: String) {
        readyBodies.insert(id)
        if (requiredBodies ?? initialBodies).isSubset(of: readyBodies) { onReady() }
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar.zIndex(10)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    heading
                    VStack(spacing: 2) {
                        ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                            MessageCard(
                                message: message,
                                startsExpanded: index == messages.count - 1 || message.isUnread,
                                allowRemoteContent: allowsRemote(message),
                                isLastMessage: index == messages.count - 1,
                                tracking: store.tracking,
                                onReady: { bodyReady(message.id) },
                                onInvalidated: onInvalidated,
                                speculative: speculative, networkGate: networkGate, isPresented: isPresented
                            )
                        }
                    }
                }
                .background(EnclosingScrollViewReader { if isPresented { store.readerScrollView = $0 } })
                .frame(maxWidth: Theme.readerWidth)
                .padding(.horizontal, 32)
                .padding(.top, 8)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity)
            }

        }
        .onAppear { requiredBodies = initialBodies; if messages.isEmpty { onReady() } }
        .quickLookPreview($store.quickLookURL, in: store.quickLookItems)
        .task(id: isPresented) {
            guard isPresented else { return }
            await store.tracking.refresh()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                await store.tracking.refresh()
            }
        }
    }

    private var current: ThreadSummary {
        store.threads.first { $0.id == thread.id } ?? thread
    }

    private func allowsRemote(_ message: MailMessage) -> Bool {
        if store.remoteContentAllowed.contains(thread.id) { return true }
        return ImageSenders.allows(message.fromEmail, defaultAllow: !blockRemoteContent,
                                   allowed: imageSenders, blocked: blockedImageSenders)
    }

    private var imageMessage: MailMessage? {
        messages.last { MessageRenderCache.containsRemoteContent($0) }
    }

    private func setImageRule(_ entry: String, allow: Bool) {
        if allow {
            blockedImageSenders = ImageSenders.removing(entry, from: blockedImageSenders)
            imageSenders = ImageSenders.adding(entry, to: imageSenders)
        } else {
            imageSenders = ImageSenders.removing(entry, from: imageSenders)
            blockedImageSenders = ImageSenders.adding(entry, to: blockedImageSenders)
            store.remoteContentAllowed.remove(thread.id)
        }
    }

    // MARK: Pieces

    private var toolbar: some View {
        TopBar {
            Button {
                store.closeThread()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                    Text(backLabel).font(.system(size: 13, weight: .medium))

                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .frame(height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.quiet)
        } trailing: {
            imageControls
            IconButton(systemImage: "person.crop.rectangle", title: "Contact details", shortcut: nil, isActive: store.showContactPane && !store.showRecentOpens) { store.showRecentOpens = false; store.showContactPane.toggle() }
            IconButton(systemImage: "checkmark", title: "Mark done", shortcut: "E") { store.archive() }
            IconButton(systemImage: "bell", title: "Snooze", shortcut: "H", isActive: current.reminder?.isPending == true) { store.showReminderPicker() }
            IconButton(systemImage: "star", title: isStarred ? "Unstar" : "Star", shortcut: "S", isActive: isStarred) { store.toggleStar() }
            AverageHumanCommandButton { store.openPalette() }
            Divider().frame(height: 16).padding(.horizontal, 4)
            IconButton(systemImage: "chevron.up", title: "Previous conversation", shortcut: "K", tooltipAlignment: .trailing) { store.move(by: -1) }
            IconButton(systemImage: "chevron.down", title: "Next conversation", shortcut: "J", tooltipAlignment: .trailing) { store.move(by: 1) }
        }
    }

    private var isStarred: Bool {
        current.isStarred || messages.contains(where: \.isStarred)
    }

    private var backLabel: String {
        if store.isSearching { return "Search" }
        if store.mailbox == .inbox, store.split != .everything { return store.split.title }
        return store.mailbox.title
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(thread.subject.isEmpty ? "(no subject)" : thread.subject)
                .font(.system(size: 24, weight: .regular))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                if let account = store.account(for: thread.account), store.accounts.count > 1 {
                    HStack(spacing: 5) {
                        AccountDot(colorIndex: account.colorIndex, size: 6)
                        Text(account.email)
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 4)
                }
                if let reminder = current.reminder {
                    reminderChip(reminder)
                }
            }
        }
    }

    /// When a waiting reminder goes off (click to change it), or why this came back.
    private func reminderChip(_ reminder: Reminder) -> some View {
        Button {
            store.showReminderPicker()
        } label: {
            HStack(spacing: 5) {
                if reminder.isPending {
                    Image(systemName: "bell").font(.system(size: 10.5, weight: .medium))
                } else {
                    Circle().fill(Theme.accent).frame(width: 7, height: 7)
                }
                Text(reminder.isPending ? ReminderText.waiting(reminder) : "Reminder returned")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Theme.accent.opacity(0.1), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.quiet)
        .clickable()
        .help(reminder.isPending ? "Change or remove (H)" : "Remind me again (H)")
    }

    @ViewBuilder
    private var imageControls: some View {
        if let message = imageMessage {
            let sender = message.fromEmail.lowercased()
            let domain = ImageSenders.domain(of: sender)
            let allowed = allowsRemote(message)
            HStack(spacing: 3) {
                Menu {
                    Toggle("Load images by default", isOn: Binding(
                        get: { !blockRemoteContent }, set: { blockRemoteContent = !$0 }
                    ))
                    Button("Use default policy for this sender") {
                        imageSenders = ImageSenders.removing(sender, from: imageSenders)
                        blockedImageSenders = ImageSenders.removing(sender, from: blockedImageSenders)
                        store.remoteContentAllowed.remove(thread.id)
                    }
                    if let domain {
                        Button("Use default policy for \(domain)") {
                            imageSenders = ImageSenders.removing(domain, from: imageSenders)
                            blockedImageSenders = ImageSenders.removing(domain, from: blockedImageSenders)
                            store.remoteContentAllowed.remove(thread.id)
                        }
                    }
                } label: {
                    Image(systemName: allowed ? "photo" : "photo.badge.exclamationmark")
                        .font(.system(size: 12))
                        .foregroundStyle(allowed ? Color.secondary : Theme.accent)
                        .frame(width: 24, height: 28)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Remote images \(allowed ? "enabled" : "blocked"). Hover for loading options; click to change the default. Images may reveal opens to their sender.")
                .accessibilityLabel("Remote image policy")
                if imageControlsExpanded {
                    imageAction("arrow.down.circle", "Load images in this conversation") {
                        store.remoteContentAllowed.insert(thread.id)
                    }
                    imageAction("person.crop.circle", "\(allowed ? "Block" : "Automatically load") future images from \(sender)") {
                        setImageRule(sender, allow: !allowed)
                    }
                    if let domain {
                        let domainAllowed = ImageSenders.allows("policy@" + domain, defaultAllow: !blockRemoteContent,
                                                               allowed: imageSenders, blocked: blockedImageSenders)
                        imageAction("globe", "\(domainAllowed ? "Block" : "Automatically load") future images from \(domain)") {
                            setImageRule(domain, allow: !domainAllowed)
                        }
                    }
                }
            }
            .padding(.horizontal, 3)
            .background(imageControlsExpanded ? Color.primary.opacity(0.05) : .clear, in: Capsule())
            .contentShape(Rectangle())
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.16)) { imageControlsExpanded = hovering }
            }
            .contextMenu {
                Button("Load images in this conversation") { store.remoteContentAllowed.insert(thread.id) }
                Button("Automatically load from \(sender)") { setImageRule(sender, allow: true) }
                Button("Block images from \(sender)") { setImageRule(sender, allow: false) }
                if let domain {
                    Button("Automatically load from \(domain)") { setImageRule(domain, allow: true) }
                    Button("Block images from \(domain)") { setImageRule(domain, allow: false) }
                }
            }
        }
    }

    private func imageAction(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        IconButton(systemImage: symbol, title: title, tooltipAlignment: .trailing, action: action)
            .transition(.opacity.combined(with: .scale(scale: 0.85)))
    }

}

struct MessageCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var colorOverride: Bool?
    @State private var prepared: PreparedEmailCache.Document?
    @State private var preparedKey: PreparedEmailCache.Request?
    private var originalColors: Bool { colorOverride ?? prepared?.preservesOriginal ?? true }
    private var adaptiveDark: Bool { colorScheme == .dark && !originalColors }
    @EnvironmentObject private var store: AppStore
    let message: MailMessage
    let startsExpanded: Bool
    let allowRemoteContent: Bool

    var isLastMessage = false
    @ObservedObject var tracking: TrackingFeed
    var onReady: (() -> Void)? = nil
    var onInvalidated: ((ReaderFailure) -> Void)? = nil
    var speculative = false
    var networkGate: WKContentRuleList? = nil
    var isPresented = true

    @State private var invitation: MeetingInvitation?
    @State private var showOriginalInvitation = false
    @State private var showDetails = false
    @State private var expanded: Bool?
    @State private var bodyHeight: CGFloat = 40
    @State private var hovering = false

    private var isExpanded: Bool { expanded ?? startsExpanded }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isExpanded {
                header
                    .contentShape(Rectangle())
                    .clickable()
                    .onTapGesture { toggleExpanded() }
            } else {
                Button(action: toggleExpanded) { collapsedHeader }
                    .buttonStyle(.plain)
                    .clickable()
                    .help("Expand message")
                    .accessibilityLabel("Expand message from " + Addresses.displayName(name: message.fromName, email: message.fromEmail))
                    .accessibilityValue(message.snippet)
            }

            if isExpanded {
                if let invitation, let calendarAttachment {
                    MeetingInvitationCard(invitation: invitation, account: message.account) {
                        store.openAttachment(AttachmentRef(attachment: calendarAttachment, account: message.account, messageId: message.id))
                    }
                    .onAppear { onReady?() }
                    Button(showOriginalInvitation ? "Hide original email" : "Show original email") { showOriginalInvitation.toggle() }
                        .buttonStyle(.textLink).font(.caption)
                        .padding(.horizontal, 22).padding(.bottom, 14)
                }
                if invitation == nil || showOriginalInvitation {
                if let prepared, preparedKey == preparationKey {
                EmailWebView(
                    html: prepared.html, account: message.account,
                    adaptiveDark: adaptiveDark,
                    height: $bodyHeight,
                    inlineImage: inlineImage,
                    onReady: onReady,
                    onInvalidated: onInvalidated,
                    speculative: speculative, networkGate: networkGate, isPresented: isPresented
                )
                .frame(height: bodyHeight)
                .padding(message.bodyHTML.isEmpty ? EdgeInsets(top: 4, leading: 20, bottom: 18, trailing: 20) : EdgeInsets(top: 4, leading: 16, bottom: 16, trailing: 16))
                .background {
                    if !message.bodyHTML.isEmpty && !adaptiveDark {
                        // Original appearance retains the sender’s light canvas.
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.white)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 8)
                    }
                }
                } else {
                    Text(message.snippet)
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                        .lineLimit(3).padding(20)
                        .accessibilityLabel("Preparing message")
                }
                }
                if !attachmentMessage.listedAttachments.isEmpty {
                    AttachmentStrip(message: attachmentMessage, loadPreviews: !speculative)
                }
                if isLastMessage, let id = tracking.id(for: message) {
                    HStack { Spacer(); ReadStatusView(feed: tracking, id: id, compact: false) }
                        .padding(.horizontal, 20).padding(.bottom, 14)
                }
            }
        }
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(isExpanded ? 0.07 : hovering ? 0.09 : 0))
                .allowsHitTesting(false)
        }
        .onAppear { if expanded == nil { expanded = startsExpanded } }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .task(id: calendarAttachment) {
            guard let attachment = calendarAttachment else { return }
            let ref = AttachmentRef(attachment: attachment, account: message.account, messageId: message.id)
            guard let data = try? await store.attachmentFiles.data(ref), !Task.isCancelled else { return }
            let parsed = await Task.detached(priority: .utility) { MeetingInvitation.parse(data) }.value
            guard !Task.isCancelled else { return }
            invitation = parsed
        }
        .task(id: preparationKey) {
            guard isExpanded else { return }
            let result = await PreparedEmailCache.shared.prepare(message, allowRemoteContent: allowRemoteContent)
            guard !Task.isCancelled else { return }
            preparedKey = preparationKey
            prepared = result
        }
    }

    private var attachmentMessage: MailMessage {
        guard invitation != nil else { return message }
        var copy = message
        // Calendar data already has an explicit Open invitation action; do not duplicate MIME alternatives.
        copy.attachments.removeAll { $0.mimeType.lowercased() == "text/calendar" || $0.filename.lowercased().hasSuffix(".ics") }
        return copy
    }

    private var calendarAttachment: Attachment? {
        message.attachments.first { ($0.mimeType.lowercased() == "text/calendar" || $0.filename.lowercased().hasSuffix(".ics")) && $0.size <= 512 * 1024 }
    }

    private var preparationKey: PreparedEmailCache.Request? {
        isExpanded ? .init(message, allowRemoteContent: allowRemoteContent) : nil
    }

    private var cardBackground: Color {
        if isExpanded {
            return !message.bodyHTML.isEmpty && !adaptiveDark ? .white : Color.primary.opacity(0.025)
        }
        return Color.primary.opacity(hovering ? 0.035 : 0)
    }

    private func toggleExpanded() {
        withAnimation(.snappy(duration: 0.18)) { expanded = !isExpanded }
    }

    private var collapsedHeader: some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) {
                Text(Addresses.displayName(name: message.fromName, email: message.fromEmail))
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                if let id = tracking.id(for: message) {
                    ReadStatusView(feed: tracking, id: id, compact: true)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: 130, alignment: .leading)
            Text(message.snippet)
                .font(.system(size: 12.5))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !message.listedAttachments.isEmpty {
                Image(systemName: "paperclip").font(.system(size: 11))
            }
            Text(message.date.listLabel)
                .font(.system(size: 11.5).monospacedDigit())
                .frame(width: 70, alignment: .trailing)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20)
        .frame(height: 30)
        .contentShape(Rectangle())
        .overlay(alignment: .leading) {
            if message.isStarred {
                Image(systemName: "star.fill").font(.system(size: 9))
                    .foregroundStyle(.yellow).padding(.leading, 5)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button {
                showDetails.toggle()
                store.messageDetailsOpen = showDetails
                store.dismissMessageDetails = {
                    store.messageDetailsDismissedAt = Date()
                    showDetails = false
                    store.messageDetailsOpen = false
                    store.dismissMessageDetails = nil
                }
            } label: {
                Text(Addresses.displayName(name: message.fromName, email: message.fromEmail))
                    .font(.system(size: 13, weight: .semibold)).lineLimit(1)
            }
            .buttonStyle(.quiet)
            .help("Sender and recipient details")
            .popover(isPresented: $showDetails) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(message.fromName).font(.headline)
                    Text(message.fromEmail).textSelection(.enabled)
                    Text("To: " + message.to).textSelection(.enabled)
                    if !message.cc.isEmpty { Text("Cc: " + message.cc).textSelection(.enabled) }
                    Text(message.date.formatted(date: .complete, time: .shortened)).foregroundStyle(.secondary)
                }.font(.system(size: 12)).padding(18).frame(maxWidth: 420, alignment: .leading)
            }
            if !isExpanded {
                Text(message.snippet).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let id = tracking.id(for: message) { ReadStatusView(feed: tracking, id: id, compact: true) }
            if isExpanded {
                if !message.bodyHTML.isEmpty, colorScheme == .dark {
                    IconButton(systemImage: originalColors ? "moon" : "sun.max", title: originalColors ? "Adapt to dark appearance" : "Show original email colors") { colorOverride = !originalColors }
                }
                IconButton(systemImage: "arrowshape.turn.up.left", title: "Reply", shortcut: "R") { store.reply(.reply, message: message) }
                IconButton(systemImage: "arrowshape.turn.up.right", title: "Forward", shortcut: "F") { store.reply(.forward, message: message) }
            }
            Text(message.date.listLabel)
                .font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary)
                .help(message.date.formatted(date: .complete, time: .shortened))
        }
        .padding(.horizontal, 20).padding(.vertical, isExpanded ? 8 : 12)
        .overlay(alignment: .leading) {
            if message.isStarred { Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(.yellow).padding(.leading, 5) }
        }
        .onChange(of: showDetails) {
            store.messageDetailsOpen = showDetails
            if !showDetails { store.messageDetailsDismissedAt = Date(); store.dismissMessageDetails = nil }
        }
        .onDisappear { if showDetails { store.messageDetailsOpen = false } }
        .environment(\.colorScheme, isExpanded && !message.bodyHTML.isEmpty && !adaptiveDark ? .light : colorScheme)
        .zIndex(2)
    }

    /// Images the body shows with `cid:` links (pasted screenshots, signature logos), fetched from Gmail.
    private var inlineImage: EmailWebView.InlineImageLoader? {
        let inline = message.attachments.filter { $0.contentId != nil }
        guard !inline.isEmpty else { return nil }
        let files = store.attachmentFiles
        let account = message.account
        let messageId = message.id
        return { contentId in
            guard let attachment = inline.first(where: { $0.contentId?.caseInsensitiveCompare(contentId) == .orderedSame }) else { return nil }
            let ref = AttachmentRef(attachment: attachment, account: account, messageId: messageId)
            let data = speculative ? await files.cachedDataOnly(ref) : try? await files.data(ref)
            guard let data else { return nil }
            return (data, attachment.mimeType)
        }
    }

    @ViewBuilder private func copyMenu(name: String, email: String) -> some View {
        Button("Copy Address") { CopyableAddress.copy(email) }
        if !name.isEmpty && name != email {
            Button("Copy Name and Address") { CopyableAddress.copy("\(name) <\(email)>", shown: email) }
        }
    }

    private var recipients: String {
        let to = Addresses.parseList(message.to).map { Addresses.displayName(name: $0.name, email: $0.email) }
        let cc = Addresses.parseList(message.cc).map { Addresses.displayName(name: $0.name, email: $0.email) }
        var line = "to " + (to.isEmpty ? "undisclosed recipients" : to.joined(separator: ", "))
        if !cc.isEmpty { line += "  ·  cc " + cc.joined(separator: ", ") }
        return line
    }
}

/// An email address you can click to copy, instead of the click opening or folding the message.
struct CopyableAddress: View {
    let email: String
    @State private var hovering = false

    var body: some View {
        Button { Self.copy(email) } label: {
            Text(email)
                .font(.system(size: 12))
                .foregroundStyle(hovering ? .secondary : .tertiary)
                .underline(hovering)
                .lineLimit(1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .clickable()
        .help("Click to copy")
    }

    static func copy(_ text: String, shown: String? = nil) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        AppStore.current?.showToast("Copied \(shown ?? text)")
    }
}
