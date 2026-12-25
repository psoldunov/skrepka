import Foundation
import Testing

@testable import SkrepkaCore

@Suite("Picker row")
struct PickerRowTests {
    /// The subtitle with fixed words for the platform's parts.
    ///
    /// - Parameter row: The row.
    /// - Returns: Its subtitle, ten seconds after the copy.
    private func subtitle(_ row: PickerRow) -> String {
        row.subtitle(age: "10 seconds ago") { "\($0) bytes" }
    }

    // MARK: - The subtitle

    @Test("the parts come in one order: type, files note, dimensions, size, lines, app, age")
    func order() {
        let image = PickerRow(
            kindName: "imageFile",
            fileCount: 1,
            imageSize: .init(width: 1402, height: 578),
            byteCount: 900,
            filesStatus: .notSynced,
            sourceApp: "Finder")
        #expect(
            subtitle(image)
                == "Image · contents not synced · 1402 × 578 · 900 bytes · Finder · 10 seconds ago")
        let text = PickerRow(kindName: "text", byteCount: 12, lineCount: 3, sourceApp: "Notes")
        #expect(subtitle(text) == "Text · 12 bytes · 3 lines · Notes · 10 seconds ago")
    }

    @Test("a part that is not known, or says nothing, is left out")
    func missingParts() {
        #expect(subtitle(PickerRow(kindName: "text", lineCount: 1)) == "Text · 10 seconds ago")
        let arrived = PickerRow(kindName: "file", fileCount: 1, filesStatus: .synced)
        #expect(subtitle(arrived) == "File · 10 seconds ago")
    }

    @Test("a copy of several files counts them, and shows neither one picture's size nor lines")
    func severalFiles() {
        let row = PickerRow(
            kindName: "imageFile",
            fileCount: 3,
            imageSize: .init(width: 1402, height: 578),
            byteCount: 900,
            lineCount: 3)
        #expect(subtitle(row) == "3 Images · 900 bytes · 10 seconds ago")
        #expect(PickerRow(kindName: "file", fileCount: 2).typeLabel == "2 Files")
        #expect(PickerRow(kindName: "folder", fileCount: 2).typeLabel == "2 Folders")
    }

    @Test("a concealed entry gives up nothing about what was copied")
    func concealed() {
        let row = PickerRow(
            kindName: "text",
            isConcealed: true,
            byteCount: 999,
            lineCount: 4,
            sourceApp: "Passwords",
            hasPreview: true)
        #expect(subtitle(row) == "Text · Passwords · 10 seconds ago")
        #expect(row.visual == .lock)
        #expect(!row.isTall)
        #expect(PickerRow(kindName: "imageFile", isConcealed: true, fileCount: 3).badge == nil)
    }

    @Test("a kind this build has never heard of is still named")
    func unknownKind() {
        let row = PickerRow(kindName: "selection", fileCount: 3)
        #expect(subtitle(row) == "Selection · 10 seconds ago")
        #expect(row.visual == .symbol(nil))
        #expect(row.badge == nil)
    }

    // MARK: - The visual

    @Test("several files lead with a stack of at most three layers, and the exact count")
    func stack() {
        let two = PickerRow(kindName: "imageFile", fileCount: 2, hasPreview: true, hasStack: true)
        #expect(two.visual == .stack(layers: 2))
        #expect(two.badge == 2)
        #expect(two.isTall)
        let many = PickerRow(kindName: "file", fileCount: 30, hasStack: true)
        #expect(many.visual == .stack(layers: 3))
        #expect(many.badge == 30)
    }

    @Test("without a stack, several pictures lead with the first of them")
    func severalWithoutAStack() {
        let row = PickerRow(kindName: "imageFile", fileCount: 3, hasPreview: true)
        #expect(row.visual == .preview)
        #expect(row.badge == 3)
    }

    @Test("a file without a picture leads with the icon of its type, at a text row's height")
    func fileIcon() {
        let row = PickerRow(kindName: "file", fileCount: 1, fileName: "report.pdf")
        #expect(row.visual == .fileIcon(name: "report.pdf"))
        #expect(!row.isTall)
        #expect(row.badge == nil)
    }

    @Test("anything else leads with its kind's symbol")
    func symbols() {
        for kind in ClipKind.allCases where kind != .file {
            let row = PickerRow(kindName: kind.rawValue)
            #expect(row.visual == .symbol(kind))
            #expect(!row.isTall)
        }
    }

    // MARK: - From a stored entry

    @Test("a stored selection takes its icon from the first name and counts files, not lines")
    func fromASummary() {
        let item = ClipSummary(
            id: UUID(),
            kind: .file,
            text: "a.pdf\nb.txt",
            sourceBundleID: nil,
            createdAt: Date(),
            isPinned: false,
            isConcealed: false,
            imageSize: nil,
            byteCount: 5,
            fileCount: 2,
            hasThumbnail: false)
        let row = PickerRow(item, sourceApp: "Finder")
        #expect(row.visual == .fileIcon(name: "a.pdf"))
        #expect(subtitle(row) == "2 Files · 5 bytes · Finder · 10 seconds ago")
    }

    /// Compared with making the summary, not with a clock: making it may read
    /// the text once, and a row that read it again would cost ten times that.
    @Test("drawing a row of a huge copy never reads its text")
    func hugeText() {
        let clock = ContinuousClock()
        let text = String(repeating: "line\n", count: 200_000)
        var item = Self.text("")
        let making = clock.measure { item = Self.text(text) }
        var subtitles: Set<String> = []
        let drawing = clock.measure {
            for _ in 0..<10 {
                let row = PickerRow(item)
                #expect(!row.isTall)
                subtitles.insert(subtitle(row))
            }
        }
        #expect(subtitles == ["Text · 200000 lines · 10 seconds ago"])
        #expect(drawing < making)
    }

    @Test(
        "a line is one with something on it, whatever ends it",
        arguments: [
            ("", 1), ("\n\n", 1), ("one", 1), ("a\r\nb\r\n", 2), ("\na\n\n\nb", 2), ("a\rb\u{0B}c\u{0C}d", 4),
            ("a\u{85}b\u{2028}c\u{2029}d", 4), ("é\n🇺🇦\n ", 3),
        ])
    func lineCount(text: String, count: Int) {
        #expect(Self.text(text).lineCount == count)
        #expect(Self.text(text, isConcealed: true).lineCount == 1)
    }

    /// A stored text entry.
    private static func text(_ text: String, isConcealed: Bool = false) -> ClipSummary {
        ClipSummary(
            id: UUID(),
            kind: .text,
            text: text,
            sourceBundleID: nil,
            createdAt: Date(),
            isPinned: false,
            isConcealed: isConcealed,
            imageSize: nil,
            byteCount: nil,
            hasThumbnail: false)
    }
}
