import Foundation
import Testing

@testable import SkrepkaCore

@Suite("Clip summary")
struct ClipSummaryTests {
    private func summary(
        kind: ClipKind,
        text: String = "",
        imageSize: ClipItem.ImageSize? = nil,
        byteCount: Int? = nil,
        fileCount: Int = 0,
        hasThumbnail: Bool = false,
        hasStackIcons: Bool = false
    ) -> ClipSummary {
        ClipSummary(
            id: UUID(),
            kind: kind,
            text: text,
            sourceBundleID: nil,
            createdAt: Date(),
            isPinned: false,
            isConcealed: false,
            imageSize: imageSize,
            byteCount: byteCount,
            fileCount: fileCount,
            hasThumbnail: hasThumbnail,
            hasStackIcons: hasStackIcons
        )
    }

    @Test("Image data is a picture")
    func imageDataIsPicture() {
        #expect(summary(kind: .image).isPicture)
    }

    @Test("An image copied as a file is a picture, though its kind says file")
    func imageFileIsPicture() {
        // The case the Settings Images tile used to miss: `public.file-url`
        // outranks `public.png`, so a screenshot copied out of Finder is `.file`
        // and counting by kind alone reported zero.
        let shot = summary(kind: .file, text: "shot.png", hasThumbnail: true)
        #expect(shot.isPicture)
    }

    @Test("A copied document is not a picture")
    func documentIsNotPicture() {
        #expect(!summary(kind: .file, text: "notes.txt").isPicture)
    }

    @Test("A picture on disk is a picture even before anything decoded it")
    func imageFileKindIsPicture() {
        #expect(summary(kind: .imageFile, text: "shot.png").isPicture)
    }

    @Test("Several file names read as a list, not as one run-on name")
    func selectionPreviewsAsAList() {
        let files = summary(kind: .imageFile, text: "a.png\nb.png\nc.png", fileCount: 3)
        #expect(files.previewText == "a.png, b.png, c.png")
        #expect(summary(kind: .text, text: "one\ntwo").previewText == "one two")
    }

    @Test("Text is never a picture")
    func textIsNotPicture() {
        #expect(!summary(kind: .text, text: "hello").isPicture)
        #expect(!summary(kind: .richText, text: "hello").isPicture)
        #expect(!summary(kind: .link, text: "https://example.com").isPicture)
    }
}
