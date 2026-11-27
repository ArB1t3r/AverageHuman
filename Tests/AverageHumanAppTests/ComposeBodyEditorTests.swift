import AppKit
import Testing
import AverageHumanCore
@testable import AverageHuman

@MainActor
struct ComposeBodyEditorTests {
    @Test func imagePositionsAndUnicodeSurviveEditing() {
        var file = OutgoingAttachment(filename: "a.png", mimeType: "image/png", data: Data())
        file.contentId = "image@averagehuman"
        let body = "你好 🌅\n" + InlineImages.token(file) + "\nAfter"
        let rendered = ComposeBodyEditor.render(body, attachments: [file], width: 600)
        #expect(rendered.string == "你好 🌅\n\u{fffc}\nAfter")
        #expect(ComposeBodyEditor.serialize(rendered) == body)
        let edited = NSMutableAttributedString(attributedString: rendered)
        let range = (edited.string as NSString).range(of: "\u{fffc}")
        edited.deleteCharacters(in: range)
        #expect(ComposeBodyEditor.serialize(edited) == "你好 🌅\n\nAfter")
    }
}

extension ComposeBodyEditorTests {
    @Test func nativeEditorUndoRestoresDeletedImage() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        let view = ImageTextView(frame: NSRect(x: 0, y: 0, width: 700, height: 400))
        window.contentView = view
        view.isRichText = true; view.allowsUndo = true
        var file = OutgoingAttachment(filename: "a.png", mimeType: "image/png", data: Data())
        file.contentId = "image@averagehuman"
        let body = "Before\n" + InlineImages.token(file) + "\nAfter"
        view.textStorage?.setAttributedString(ComposeBodyEditor.render(body, attachments: [file], width: 600))
        let range = (view.string as NSString).range(of: "\u{fffc}")
        view.insertText("", replacementRange: range)
        #expect(!ComposeBodyEditor.serialize(view.attributedString()).contains(InlineImages.token(file)))
        view.undoManager?.undo()
        #expect(ComposeBodyEditor.serialize(view.attributedString()) == body)
    }
}

extension ComposeBodyEditorTests {
    @Test func fileDropUsesNativeInsertionPointInsteadOfPastingFilePath() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        let view = ImageTextView(frame: NSRect(x: 0, y: 0, width: 700, height: 400))
        window.contentView = view
        view.string = "Before\nAfter"
        let drag = FileDrag(window: window)
        let file = URL(fileURLWithPath: "/tmp/inline-drop-fixture.png")
        drag.draggingPasteboard.writeObjects([file as NSURL])
        defer { drag.draggingPasteboard.releaseGlobally() }
        var received: [URL] = []
        var offset: Int?
        view.onFiles = { received = $0; offset = $1 }
        #expect(view.draggingEntered(drag) == .copy)
        #expect(view.prepareForDragOperation(drag))
        #expect(view.performDragOperation(drag))
        #expect(received == [file])
        #expect(offset != nil)
        #expect(view.string == "Before\nAfter")
    }
}

@MainActor
private final class FileDrag: NSObject, NSDraggingInfo {
    var draggingDestinationWindow: NSWindow?
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { NSPoint(x: 20, y: 380) }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    let draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    init(window: NSWindow) { draggingDestinationWindow = window }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
