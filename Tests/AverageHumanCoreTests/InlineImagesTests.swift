import Foundation
import Testing
@testable import AverageHumanCore

struct InlineImagesTests {
    func image() -> OutgoingAttachment {
        var file = OutgoingAttachment(filename: "photo.png", mimeType: "image/png", data: Data([1,2,3]))
        file.contentId = "image-123@averagehuman"
        return file
    }
    @Test func inlineImageSurvivesRecoveryAndUsesRelatedMIME() throws {
        let file = image()
        var draft = Draft(from: "me@example.com", body: "Before\n" + InlineImages.token(file) + "\nAfter", attachments: [file])
        draft = try JSONDecoder().decode(Draft.self, from: JSONEncoder().encode(draft))
        let mime = MIMEBuilder.rfc822(draft, fromName: "Me")
        #expect(mime.contains("multipart/related"))
        #expect(mime.contains("multipart/alternative"))
        #expect(mime.contains("Content-ID: <image-123@averagehuman>"))
        #expect(mime.contains("Content-Disposition: inline;"))
        #expect(!mime.contains("multipart/mixed"))
        #expect(draft.fullBody == "Before\n[Image: photo.png]\nAfter")
        let html = InlineImages.html(draft.body, attachments: draft.attachments)
        #expect(html.contains("src=\"cid:image-123@averagehuman\""))
        #expect(!html.contains("[[ah-image:"))
        #expect(InlineImages.editableBody(html: html, fallback: "", attachments: draft.attachments).contains(InlineImages.token(file)))
    }
    @Test func removedImageIsNotSentAndOrdinaryAttachmentStillIs() {
        let file = image()
        let pdf = OutgoingAttachment(filename: "doc.pdf", mimeType: "application/pdf", data: Data([4,5]))
        let draft = Draft(from: "me@example.com", body: "Image deleted", attachments: [file, pdf])
        let mime = MIMEBuilder.rfc822(draft, fromName: "Me")
        #expect(!mime.contains("Content-ID:"))
        #expect(!mime.contains("photo.png"))
        #expect(mime.contains("Content-Disposition: attachment; filename=\"doc.pdf\""))
    }
    @Test func mixedInlineAndRegularFilesKeepTheirRoles() {
        let file = image()
        let other = OutgoingAttachment(filename: "other.png", mimeType: "image/png", data: Data([4]))
        let draft = Draft(from: "me@example.com", body: InlineImages.token(file), attachments: [file, other])
        let mime = MIMEBuilder.rfc822(draft, fromName: "Me")
        #expect(mime.contains("multipart/mixed"))
        #expect(mime.contains("multipart/related"))
        #expect(mime.contains("Content-Disposition: attachment; filename=\"other.png\""))
    }
}
