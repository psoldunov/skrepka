import Foundation
import SkrepkaCore
import SkrepkaIPC
import SkrepkaSync
import Testing

@testable import SkrepkaDaemon
@testable import SkrepkaLinuxPlatform

/// Spelling a paste plan as a Linux selection.
@Suite("Linux clipboard writer")
struct ClipboardWriterTests {
    private func targets(
        kind: ClipKind = .text, _ held: [String: Data], files: [URL] = [], style: PasteStyle = .rich
    ) throws -> [String: Data] {
        let row = PastePlan.Row(
            kind: kind,
            contents: ClipContents(payload: ClipPayload(representations: held), fileURLs: files),
            text: "",
            contentHash: "",
            isForeign: false
        )
        return LinuxClipboardWriter.targets(for: try #require(PastePlan(row, style: style) { _ in [] }))
    }

    @Test("a stored type becomes its Linux target, and one with no target is dropped")
    func namesLinuxTargets() throws {
        let held = [
            PasteboardType.string: Data("hello".utf8), PasteboardType.html: Data("<b>hello</b>".utf8),
            PasteboardType.rtfd: Data([1, 2, 3]),
        ]

        #expect(
            try targets(held) == [
                "text/plain;charset=utf-8": Data("hello".utf8), "text/html": Data("<b>hello</b>".utf8),
            ])
        #expect(try targets(held, style: .plainText) == ["text/plain;charset=utf-8": Data("hello".utf8)])
        #expect(try targets([PasteboardType.rtfd: Data([1])]).isEmpty)
    }

    @Test("a local multi-file row offers every file in both list formats, and no text it did not have")
    func offersEveryLocalFile() throws {
        let files = [URL(filePath: "/home/deck/a.txt"), URL(filePath: "/home/deck/b.txt")]

        let targets = try targets(
            kind: .file, [PasteboardType.fileURL: Data(files[0].absoluteString.utf8)], files: files)

        #expect(
            targets == [
                "text/uri-list": Data("file:///home/deck/a.txt\r\nfile:///home/deck/b.txt".utf8),
                "x-special/gnome-copied-files":
                    Data("copy\nfile:///home/deck/a.txt\nfile:///home/deck/b.txt".utf8),
            ])
    }
}

/// A clip submitted over the bus rather than read off the clipboard.
@Suite("Client submissions")
struct SubmissionTests {
    /// A client can name the window that had focus, where a backend reading the
    /// clipboard cannot, which makes the exclusion list work on GNOME.
    @Test("a submission becomes a snapshot the ordinary capture rules judge")
    func submissionGoesThroughCaptureRules() {
        let snapshot = LinuxSubmission.snapshot(
            representations: ["text/plain;charset=utf-8": Data("hello".utf8)],
            sourceApplication: "org.gnome.Nautilus",
            isConcealed: false,
            capturedAt: Date()
        )
        let decision = CaptureRules().decide(snapshot)
        let item = decision.item
        #expect(item?.text == "hello")
        #expect(item?.sourceBundleID == "org.gnome.Nautilus")
    }

    @Test("a concealed submission is refused, not stored")
    func refusesConcealedSubmissions() {
        let snapshot = LinuxSubmission.snapshot(
            representations: ["text/plain;charset=utf-8": Data("hunter2".utf8)],
            sourceApplication: nil,
            isConcealed: true,
            capturedAt: Date()
        )
        let decision = CaptureRules().decide(snapshot)
        #expect(decision.item == nil)
        #expect(decision == .rejectedPrivacyMarker)
    }

    @Test("the exclusion list applies to a submission too")
    func honoursTheExclusionList() {
        let snapshot = LinuxSubmission.snapshot(
            representations: ["text/plain;charset=utf-8": Data("hello".utf8)],
            sourceApplication: "org.keepassxc.KeePassXC",
            isConcealed: false,
            capturedAt: Date()
        )
        let rules = CaptureRules(excludedBundleIDs: ["org.keepassxc.KeePassXC"])
        #expect(rules.decide(snapshot).item == nil)
    }

    /// The result is an empty snapshot, rejected as an unreadable clipboard is.
    @Test("a type this build cannot name is dropped, and nothing else is stored")
    func dropsUnmappableTypes() {
        let snapshot = LinuxSubmission.snapshot(
            representations: ["application/x-nothing-here": Data([1, 2, 3])],
            sourceApplication: nil,
            isConcealed: false,
            capturedAt: Date()
        )
        #expect(snapshot.representations.isEmpty)
        #expect(CaptureRules().decide(snapshot).item == nil)
    }

    @Test("base64 that is not base64 is refused before anything is stored")
    func refusesBadBase64() {
        let request = SubmitRequest(representations: ["text/plain;charset=utf-8": "not base64!!"])
        // Nil rather than a partial dictionary: a submission with one
        // unreadable representation would otherwise store a clip that pastes
        // as something different from what was copied.
        #expect(request.decodedRepresentations() == nil)
    }

    @Test("a well-formed submission decodes")
    func decodesBase64() throws {
        let bytes = Data("hello".utf8)
        let request = SubmitRequest(
            representations: ["text/plain;charset=utf-8": bytes.base64EncodedString()])
        let decoded = try #require(request.decodedRepresentations())
        #expect(decoded["text/plain;charset=utf-8"] == bytes)
    }
}
