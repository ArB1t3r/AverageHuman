import SwiftUI
import AppKit
import AverageHumanCore

struct MeetingInvitationCard: View {
    @EnvironmentObject private var store: AppStore
    @State private var sendingResponse = false
    @State private var responseError: String?
    @State private var submittedResponse: CalendarEvent.Response?
    let invitation: MeetingInvitation
    let account: String
    let openInvitation: () -> Void
    @State private var expandedPeople = false
    @State private var expandedDetails = false

    private var currentResponse: CalendarEvent.Response? {
        if let response = submittedResponse ?? store.calendar.invitationResponses[account + "|" + invitation.uid] { return response }
        let status = invitation.attendees.first { $0.email.caseInsensitiveCompare(account) == .orderedSame }?.response.lowercased()
        return status.flatMap(CalendarEvent.Response.init(rawValue:))
    }
    private var when: String {
        guard let start = invitation.start else {
            return invitation.rawStart + " · " + (invitation.timeZone ?? "Unknown time zone")
        }
        let date = DateFormatter()
        date.dateStyle = .full
        date.timeStyle = .none
        if invitation.allDay {
            if let end = invitation.end, end.timeIntervalSince(start) > 86_400,
               let inclusiveEnd = Calendar.current.date(byAdding: .day, value: -1, to: end) {
                return date.string(from: start) + " – " + date.string(from: inclusiveEnd) + " · All day"
            }
            return date.string(from: start) + " · All day"
        }
        let time = DateFormatter()
        time.dateFormat = "HH:mm"
        var value = date.string(from: start) + " · " + time.string(from: start)
        if let end = invitation.end {
            value += " – " + (Calendar.current.isDate(start, inSameDayAs: end) ? "" : date.string(from: end) + " · ") + time.string(from: end)
        }
        return value
    }
    private var people: [MeetingInvitation.Person] {
        var result = invitation.attendees
        if let organizer = invitation.organizer, !result.contains(where: { $0.email.caseInsensitiveCompare(organizer.email) == .orderedSame }) { result.insert(organizer, at: 0) }
        return result
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: invitation.cancelled ? "calendar.badge.exclamationmark" : "calendar")
                    .font(.system(size: 25, weight: .medium)).foregroundStyle(.tint)
                    .frame(width: 48, height: 48).background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 5) {
                    Text(invitation.cancelled ? "Cancelled invitation" : invitation.recurring ? "Recurring meeting" : "Meeting invitation")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(invitation.title.isEmpty ? "Meeting" : invitation.title).font(.system(size: 18, weight: .semibold)).textSelection(.enabled)
                }
                Spacer(minLength: 0)
            }
            if !invitation.cancelled && !invitation.uid.isEmpty {
                HStack(spacing: 10) {
                    Text("RSVP").foregroundStyle(.secondary).frame(width: 85, alignment: .leading)
                    ForEach([CalendarEvent.Response.accepted, .tentative, .declined], id: \.rawValue) { response in
                        Button {
                            sendingResponse = true
                            responseError = nil
                            Task {
                                do {
                                    try await store.respondToInvitation(invitation, account: account, response: response)
                                    submittedResponse = response
                                } catch { responseError = error.localizedDescription }
                                sendingResponse = false
                            }
                        } label: {
                            Text(response == .accepted ? "Yes" : response == .tentative ? "Maybe" : "No")
                        }
                        .buttonStyle(MeetingActionButtonStyle(prominent: currentResponse == response))
                        .disabled(sendingResponse || invitation.recurring)
                        .help(invitation.recurring ? "Open invitation to choose which occurrence to reply to" : "Send your attendance response to the organizer")
                    }
                    if sendingResponse { ProgressView().controlSize(.small) }
                }
                if invitation.recurring { Text("Reply to recurring meetings using Open invitation.").font(.caption).foregroundStyle(.secondary) }
                if let responseError { Text(responseError).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
            }
            Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 15) {
                GridRow(alignment: .top) {
                    label("When", icon: "clock")
                    VStack(alignment: .leading, spacing: 5) {
                        Text(when).textSelection(.enabled)
                        if !invitation.allDay, let start = invitation.start {
                            Text("Your time · \(TimeZone.current.identifier) (\(TimeZone.current.abbreviation(for: start) ?? ""))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if !invitation.location.isEmpty || invitation.joinURL != nil {
                    GridRow(alignment: .top) {
                        label("Where", icon: "video")
                        VStack(alignment: .leading, spacing: 5) {
                            if let url = invitation.joinURL { Text(url.host ?? "Online meeting").foregroundStyle(.secondary) }
                            if !invitation.location.isEmpty, invitation.location != invitation.joinURL?.absoluteString {
                                Text(invitation.location).textSelection(.enabled)
                            }
                        }
                    }
                }
                if !people.isEmpty {
                    GridRow(alignment: .top) {
                        label("Who", icon: "person.2")
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(Array(people.enumerated()), id: \.offset) { _, person in
                                Text(person.email.caseInsensitiveCompare(account) == .orderedSame ? "You" : person.name.isEmpty ? person.email : person.name)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Button(expandedPeople ? "Hide details" : "Participant details") { expandedPeople.toggle() }.buttonStyle(.textLink)
                            if expandedPeople {
                                ForEach(Array(people.enumerated()), id: \.offset) { _, person in
                                    Text(person.email + (person.email == invitation.organizer?.email ? " · Organizer" : "") + " · " + person.response.lowercased().replacingOccurrences(of: "-", with: " "))
                                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                }
                            }
                        }
                    }
                }
            }
            if !invitation.details.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Button { expandedDetails.toggle() } label: {
                        Label("About this meeting", systemImage: expandedDetails ? "chevron.down" : "chevron.right")
                    }.buttonStyle(.textLink)
                    if expandedDetails {
                        Text(invitation.details).font(.callout).foregroundStyle(.secondary)
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            HStack(spacing: 10) {
                if let url = invitation.joinURL, !invitation.cancelled {
                    Link(destination: url) { Label("Join meeting", systemImage: "video.fill") }.buttonStyle(MeetingActionButtonStyle(prominent: true))
                        .help("Open \(url.host ?? "meeting") in your browser")
                    Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url.absoluteString, forType: .string) } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(MeetingActionButtonStyle()).help("Copy meeting link").accessibilityLabel("Copy meeting link")
                }
                Spacer()
                Button("Open invitation", action: openInvitation).buttonStyle(MeetingActionButtonStyle())
                    .help("Open the original calendar invitation in your calendar app to review or respond")
            }.controlSize(.large)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor.opacity(0.18)))
        .padding(.horizontal, 16).padding(.bottom, 12)
    }
    private func label(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon).font(.callout).foregroundStyle(.secondary).frame(width: 85, alignment: .leading)
    }
}

/// Stable geometry: hover changes color and border only, so nearby controls never move.
private struct MeetingActionButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        ActionBody(configuration: configuration, prominent: prominent)
    }
    private struct ActionBody: View {
        let configuration: Configuration
        let prominent: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovered = false
        private var active: Bool { enabled && hovered }
        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(prominent ? Theme.accent : Color.primary)
                .padding(.horizontal, 14).frame(minHeight: 34)
                .background((prominent ? Theme.accent : Color.primary).opacity(
                    configuration.isPressed && enabled ? 0.25 : active ? 0.18 : prominent ? 0.11 : 0.06
                ), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(
                    (prominent ? Theme.accent : Color.primary).opacity(active ? 0.5 : 0.14)
                ))
                .contentShape(RoundedRectangle(cornerRadius: 8))
                .opacity(enabled ? 1 : 0.4)
                .pointerStyle(enabled ? .link : nil)
                .onHover { hovered = $0 }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: active)
        }
    }
}
