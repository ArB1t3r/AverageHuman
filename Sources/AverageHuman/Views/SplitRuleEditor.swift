import AverageHumanCore
import SwiftUI

struct SplitRuleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var tag: Tag
    @State private var options: SplitOptions
    let labels: [Tag]
    let apply: (Tag) -> Void

    init(tag: Tag, labels: [Tag], apply: @escaping (Tag) -> Void) {
        _tag = State(initialValue: tag)
        _options = State(initialValue: tag.splitOptions ?? SplitOptions())
        self.labels = labels; self.apply = apply
    }
    private var error: String? { SplitDefinition.validationError(options.query) }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Split Inbox settings").font(.title2.weight(.semibold))
            Form {
                Section {
                    TextField("Name", text: $tag.name)
                    Toggle("Enable tag and inbox split", isOn: $tag.isSplit)
                    Toggle("Hide this Split Inbox when empty", isOn: $options.hideWhenEmpty)
                        .disabled(!tag.isSplit)
                }
                Section("Definition") {
                    TextField("Search rule", text: $options.query, axis: .vertical)
                        .lineLimit(2...4).textFieldStyle(.roundedBorder)
                    Text("from:alice@example.com OR to:feedback@example.com\nsubject:\"survey results\" AND -from:notifications@example.com")
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                    Text("Supports from, to, cc, subject, label/tag, account, is:unread/read/starred, has:attachment; AND, OR, NOT and parentheses. Label rules match local tags or Gmail label IDs. Bcc and regular expressions are not supported.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let error { Text(error).font(.caption).foregroundStyle(.orange) }
                }
                Section("AI classification") {
                    TextField("Describe emails that belong here (optional)", text: $tag.description, axis: .vertical).lineLimit(2...4)
                    Text("Leave blank for rules only. Descriptions use your selected local or cloud model.")
                        .font(.caption).foregroundStyle(.secondary)
                    Picker("Combine definition with AI labels", selection: $options.matchAll) {
                        Text("OR · either matches").tag(false)
                        Text("AND · both match").tag(true)
                    }
                    if !labels.filter({ $0.name != tag.name && !$0.description.isEmpty }).isEmpty {
                        DisclosureGroup("Include existing Auto Labels") {
                            ForEach(labels.filter { $0.name != tag.name && !$0.description.isEmpty }) { label in
                                Toggle(label.name, isOn: Binding(get: { options.autoLabels.contains(label.name) }, set: { enabled in
                                    options.autoLabels.removeAll { $0 == label.name }
                                    if enabled { options.autoLabels.append(label.name) }
                                }))
                            }
                        }
                    }
                }
            }.formStyle(.grouped)
            HStack {
                Text("Rules run locally. Changes are committed with Save in Tags.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") { tag.splitOptions = options; apply(tag); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(error != nil || tag.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(20).frame(width: 620, height: 610)
    }
}
