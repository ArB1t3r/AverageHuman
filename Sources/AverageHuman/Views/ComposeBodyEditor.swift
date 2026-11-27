import AppKit
import SwiftUI
import AverageHumanCore

/// Native text editing keeps keyboard navigation, undo and the drop insertion caret.
struct ComposeBodyEditor: NSViewRepresentable {
    @Binding var body: String
    var attachments: [OutgoingAttachment]
    @Binding var selection: TextSelection?
    @Binding var contentHeight: CGFloat
    var isFocused: Bool
    var onFocus: () -> Void
    var onFiles: ([URL], Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> ImageTextView {
        let view = ImageTextView()
        view.isRichText = true
        view.importsGraphics = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 5, height: 8)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.textContainer?.widthTracksTextView = true
        view.onFocus = { [weak coordinator = context.coordinator] in coordinator?.parent.onFocus() }
        view.delegate = context.coordinator
        view.registerForDraggedTypes([.fileURL])
        view.onFiles = { [weak coordinator = context.coordinator, weak view] urls, offset in
            guard let coordinator, let view else { return }
            let prefix = view.attributedString().attributedSubstring(from: NSRange(location: 0, length: offset))
            coordinator.parent.onFiles(urls, Self.serialize(prefix).utf16.count)
        }
        return view
    }
    func updateNSView(_ view: ImageTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard !coordinator.updating else { return }
        coordinator.updating = true
        defer { coordinator.updating = false }
        if Self.serialize(view.attributedString()) != body || coordinator.files != attachments {
            let caret = view.selectedRange()
            let rendered = Self.render(body, attachments: attachments, width: max(200, view.bounds.width - 20))
            if coordinator.initialized {
                view.insertText(rendered, replacementRange: NSRange(location: 0, length: view.string.utf16.count))
            } else { view.textStorage?.setAttributedString(rendered) }
            coordinator.initialized = true
            view.setSelectedRange(NSRange(location: min(caret.location, view.string.utf16.count), length: 0))
            coordinator.files = attachments
        }
        if isFocused, view.window?.firstResponder !== view {
            DispatchQueue.main.async { [weak view] in
                guard let view else { return }; view.window?.makeFirstResponder(view)
            }
        }
        view.typingAttributes = Self.attributes
        if let selection, selection != coordinator.lastSelection, case .selection(let range) = selection.indices,
           range.upperBound <= body.endIndex {
            let prefix = String(body[..<range.lowerBound]), selected = String(body[range])
            let start = Self.render(prefix, attachments: attachments, width: 600).length
            let count = Self.render(selected, attachments: attachments, width: 600).length
            view.setSelectedRange(NSRange(location: start, length: count))
        }
        coordinator.lastSelection = selection
        coordinator.initialized = true
        coordinator.measure(view)
    }
    static var attributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 5
        return [.font: NSFont.systemFont(ofSize: 14.5), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
    }
    static func render(_ body: String, attachments: [OutgoingAttachment], width: CGFloat) -> NSAttributedString {
        let result = NSMutableAttributedString(string: body, attributes: attributes)
        for file in attachments where file.contentId != nil {
            let token = InlineImages.token(file)
            var range = (result.string as NSString).range(of: token)
            while range.location != NSNotFound {
                let attachment = NSTextAttachment()
                let image = file.data.flatMap(NSImage.init(data:)) ?? NSImage(systemSymbolName: "photo", accessibilityDescription: file.filename)!
                let ratio = min(1, width / max(1, image.size.width), 320 / max(1, image.size.height))
                attachment.image = image
                attachment.bounds = CGRect(x: 0, y: 0, width: max(24, image.size.width * ratio), height: max(24, image.size.height * ratio))
                let replacement = NSMutableAttributedString(attachment: attachment)
                replacement.addAttribute(.inlineImageToken, value: token, range: NSRange(location: 0, length: 1))
                result.replaceCharacters(in: range, with: replacement)
                range = (result.string as NSString).range(of: token)
            }
        }
        return result
    }
    static func serialize(_ value: NSAttributedString) -> String {
        var text = ""
        value.enumerateAttribute(.inlineImageToken, in: NSRange(location: 0, length: value.length)) { token, range, _ in
            text += (token as? String) ?? value.attributedSubstring(from: range).string
        }
        return text
    }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposeBodyEditor
        var updating = false
        var initialized = false
        var files: [OutgoingAttachment] = []
        var lastSelection: TextSelection?
        init(_ parent: ComposeBodyEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard !updating, let view = notification.object as? NSTextView else { return }
            parent.body = ComposeBodyEditor.serialize(view.attributedString())
            textViewDidChangeSelection(notification)
            measure(view)
        }
        func textViewDidChangeSelection(_ notification: Notification) {
            guard !updating, let view = notification.object as? NSTextView else { return }
            let selected = view.selectedRange()
            let prefix = ComposeBodyEditor.serialize(view.attributedString().attributedSubstring(from: NSRange(location: 0, length: selected.location)))
            let text = ComposeBodyEditor.serialize(view.attributedString().attributedSubstring(from: selected))
            let body = ComposeBodyEditor.serialize(view.attributedString())
            if let range = Range(NSRange(location: prefix.utf16.count, length: text.utf16.count), in: body) {
                lastSelection = TextSelection(range: range)
                parent.selection = lastSelection
            }
        }
        func measure(_ view: NSTextView) {
            guard let layout = view.layoutManager, let container = view.textContainer else { return }
            layout.ensureLayout(for: container)
            let height = max(64, layout.usedRect(for: container).height + 20)
            if abs(parent.contentHeight - height) > 1 {
                DispatchQueue.main.async { [weak self] in self?.parent.contentHeight = height }
            }
        }
    }
}
private extension NSAttributedString.Key {
    static let inlineImageToken = NSAttributedString.Key("AverageHumanInlineImageToken")
}
final class ImageTextView: NSTextView {
    var onFiles: (([URL], Int) -> Void)?
    var onFocus: (() -> Void)?
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { DispatchQueue.main.async { [weak self] in self?.onFocus?() } }
        return accepted
    }
    override func paste(_ sender: Any?) {
        // External rich text cannot introduce untracked embedded files or formatting.
        pasteAsPlainText(sender)
    }
    private func urls(_ sender: NSDraggingInfo) -> [URL] {
        (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if !urls(sender).isEmpty { return .copy }
        return super.draggingEntered(sender)
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !urls(sender).isEmpty else { return super.draggingUpdated(sender) }
        let point = convert(sender.draggingLocation, from: nil)
        setSelectedRange(NSRange(location: characterIndexForInsertion(at: point), length: 0))
        return .copy
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        !urls(sender).isEmpty || super.prepareForDragOperation(sender)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let files = urls(sender)
        guard !files.isEmpty else { return super.performDragOperation(sender) }
        let point = convert(sender.draggingLocation, from: nil)
        let offset = characterIndexForInsertion(at: point)
        window?.makeFirstResponder(self)
        setSelectedRange(NSRange(location: offset, length: 0))
        onFiles?(files, offset)
        return true
    }
}
