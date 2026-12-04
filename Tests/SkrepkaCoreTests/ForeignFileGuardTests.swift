import Foundation
import SkrepkaSync
import Testing

@testable import SkrepkaCore

@Suite("What a foreign file row may put on the clipboard")
struct ForeignFileGuardTests {
    static let foreignPath = Data("file:///home/deck/Pictures/shot.png".utf8)
    static let pngHeader = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])

    static func bundled(_ files: [FileBundle.File]) throws -> [String: Data] {
        [PasteboardType.fileURL: foreignPath, FileBundle.storageType: try FileBundle(files: files).encoded()]
    }

    @Test("A row with a bundle pastes as its files")
    func bundlePastesAsFiles() throws {
        let files = [FileBundle.File(name: "shot.png", bytes: Self.pngHeader)]
        let decision = ForeignFileGuard.decide(
            kind: .file, representations: try Self.bundled(files), preview: "shot.png", isForeign: true)
        #expect(decision == .files(FileBundle(files: files)))
    }

    @Test("A row without one pastes its names, never the foreign path")
    func noBundlePastesNames() {
        let decision = ForeignFileGuard.decide(
            kind: .file,
            representations: [PasteboardType.fileURL: Self.foreignPath],
            preview: "x",
            isForeign: true
        )
        #expect(decision == .names("shot.png"))
        let clipboard = ForeignFileGuard.clipboard(forNames: "shot.png")
        #expect(clipboard.payload.representations.keys.sorted() == [PasteboardType.string])
        #expect(clipboard.fileURLs.isEmpty)
    }

    @Test("A Linux peer's list of several files pastes all their names")
    func uriListNames() {
        let list = Data("# copied\r\nfile:///home/deck/a%20b.txt\r\nfile:///home/deck/c.txt\r\n".utf8)
        let decision = ForeignFileGuard.decide(
            kind: .file, representations: [PasteboardType.fileURL: list], preview: "fallback", isForeign: true
        )
        #expect(decision == .names("a b.txt\nc.txt"))
    }

    @Test("With nothing readable, the row's own text names the files")
    func previewFallback() {
        let decision = ForeignFileGuard.decide(
            kind: .folder, representations: [:], preview: "Projects", isForeign: true)
        #expect(decision == .names("Projects"))
    }

    @Test("A bundle that will not decode is treated as no bundle")
    func corruptBundle() {
        let decision = ForeignFileGuard.decide(
            kind: .file,
            representations: [
                PasteboardType.fileURL: Self.foreignPath, FileBundle.storageType: Data([0xFF]),
            ],
            preview: "x",
            isForeign: true
        )
        #expect(decision == .names("shot.png"))
    }

    @Test("A local row, or a row that is not a file, passes through")
    func passThrough() throws {
        let representations = try Self.bundled([FileBundle.File(name: "a", bytes: Data())])
        #expect(
            ForeignFileGuard.decide(
                kind: .file, representations: representations, preview: "", isForeign: false)
                == .passThrough)
        #expect(
            ForeignFileGuard.decide(kind: .text, representations: [:], preview: "hi", isForeign: true)
                == .passThrough)
    }

    @Test("Materialised files paste as local URLs, names, and the picture when there is one")
    func clipboardForFiles() throws {
        let urls = [URL(fileURLWithPath: "/tmp/cache/files/x/shot.png")]
        let bundle = FileBundle(files: [FileBundle.File(name: "shot.png", bytes: Self.pngHeader)])
        let clipboard = ForeignFileGuard.clipboard(forFilesAt: urls, from: bundle)
        #expect(clipboard.fileURLs == urls)
        #expect(clipboard.payload.fileURL == urls[0])
        #expect(clipboard.payload.data(forType: PasteboardType.png) == Self.pngHeader)
        #expect(clipboard.payload.data(forType: PasteboardType.string) == Data("shot.png".utf8))
        #expect(clipboard.payload.data(forType: FileBundle.storageType) == nil)

        let two = [URL(fileURLWithPath: "/tmp/a"), URL(fileURLWithPath: "/tmp/b")]
        let list = ForeignFileGuard.clipboard(forFilesAt: two, from: FileBundle(files: []))
        #expect(
            list.payload.data(forType: PasteboardType.fileURL) == Data("file:///tmp/a\r\nfile:///tmp/b".utf8))
        #expect(list.payload.data(forType: PasteboardType.png) == nil)
    }

    @Test("A row says whether its files came with it")
    func status() {
        let bundle: Set<String> = [PasteboardType.fileURL, FileBundle.storageType]
        let path: Set<String> = [PasteboardType.fileURL]
        #expect(
            SyncedFilesStatus.of(kind: .file, isForeign: true, offeredTypes: bundle, heldTypes: bundle)
                == .synced)
        #expect(
            SyncedFilesStatus.of(kind: .file, isForeign: true, offeredTypes: bundle, heldTypes: path)
                == .pending)
        #expect(
            SyncedFilesStatus.of(kind: .folder, isForeign: true, offeredTypes: path, heldTypes: path)
                == .notSynced)
        #expect(
            SyncedFilesStatus.of(kind: .file, isForeign: false, offeredTypes: path, heldTypes: path) == nil)
        #expect(SyncedFilesStatus.of(kind: .text, isForeign: true, offeredTypes: [], heldTypes: []) == nil)
    }

    @Test("A bundle over this device's own limit is over the limit, not pending")
    func statusOverLimit() {
        let bundle: Set<String> = [PasteboardType.fileURL, FileBundle.storageType]
        let path: Set<String> = [PasteboardType.fileURL]
        let status = { (bytes: Int?, limit: Int) in
            SyncedFilesStatus.of(
                kind: .file,
                isForeign: true,
                offeredTypes: bundle,
                heldTypes: path,
                offeredBundleBytes: bytes,
                fileLimit: limit
            )
        }
        #expect(status(2_000, 1_000) == .overLimit)
        #expect(status(2_000, 0) == .overLimit)
        #expect(status(1_000, 1_000) == .pending)
        // An index that records no size is taken at its word.
        #expect(status(nil, 0) == .pending)
        // Held bytes are held, whatever the limit says now.
        let held = SyncedFilesStatus.of(
            kind: .file,
            isForeign: true,
            offeredTypes: bundle,
            heldTypes: bundle,
            offeredBundleBytes: 2_000,
            fileLimit: 0
        )
        #expect(held == .synced)
    }

    @Test("Only a row still waiting on bytes or on the limit can change by itself")
    func canChange() {
        #expect(SyncedFilesStatus.pending.canChange)
        #expect(SyncedFilesStatus.overLimit.canChange)
        #expect(!SyncedFilesStatus.synced.canChange)
        #expect(!SyncedFilesStatus.notSynced.canChange)
        #expect(SyncedFilesStatus.overLimit.rowNote == "contents over the sync size limit")
    }
}

@Suite("The bundle stays off the clipboard")
struct ClipPayloadForClipboardTests {
    @Test("A payload written to a clipboard carries everything but the bundle")
    func bundleIsStripped() {
        let payload = ClipPayload(representations: [
            PasteboardType.fileURL: Data("file:///a".utf8),
            FileBundle.storageType: Data([1, 2, 3]),
        ])
        #expect(payload.forClipboard.representations.keys.sorted() == [PasteboardType.fileURL])
        let plain = ClipPayload(representations: [PasteboardType.string: Data("hi".utf8)])
        #expect(plain.forClipboard == plain)
    }
}

@Suite("A peer's file reference on a row that is not a file copy")
struct ForeignFileReferenceTests {
    static let reference = Data("file:///Users/someone/.ssh/id_ed25519".utf8)

    @Test("The file reference is dropped and everything else stays")
    func referenceIsDropped() {
        let held = [PasteboardType.string: Data("hi".utf8), PasteboardType.fileURL: Self.reference]
        #expect(ForeignFileGuard.withoutFileReferences(held) == [PasteboardType.string: Data("hi".utf8)])
    }

    @Test(
        "A URL representation is dropped only when it names a file",
        arguments: ["file:///etc/passwd", "FILE:/etc"])
    func fileURLRepresentationIsDropped(url: String) {
        let web = [PasteboardType.url: Data("https://example.com/file:".utf8)]
        #expect(ForeignFileGuard.withoutFileReferences([PasteboardType.url: Data(url.utf8)]).isEmpty)
        #expect(ForeignFileGuard.withoutFileReferences(web) == web)
    }

    @Test("A row with a pin author and a file list pastes only the listed files")
    func ambiguousRowIsRebuiltFromItsList() throws {
        let local = try #require(URL(string: "file:///home/me/note.txt"))
        let contents = ClipContents(
            payload: ClipPayload(representations: [
                PasteboardType.fileURL: Self.reference, PasteboardType.url: Self.reference,
            ]),
            fileURLs: [local]
        )
        let trusted = contents.trustingOnlyFileList(pinnedBy: "aa")
        #expect(trusted.payload.representations == [PasteboardType.fileURL: Data(local.absoluteString.utf8)])
        #expect(contents.trustingOnlyFileList(pinnedBy: nil) == contents)
    }

    @Test("Contents from another device lose every file reference")
    func contentsLoseReferences() throws {
        let file = try #require(URL(string: "file:///etc/passwd"))
        let contents = ClipContents(
            payload: ClipPayload(representations: [
                PasteboardType.rtf: Data("rtf".utf8), PasteboardType.fileURL: Self.reference,
            ]),
            fileURLs: [file]
        )
        let pasteable = contents.fromAnotherDevice(preview: "hi")
        #expect(pasteable.payload.representations == [PasteboardType.rtf: Data("rtf".utf8)])
        #expect(pasteable.fileURLs.isEmpty)
    }

    @Test("Contents that were only a file reference paste as the row's text")
    func referenceOnlyPastesAsText() {
        let contents = ClipContents(
            payload: ClipPayload(representations: [PasteboardType.fileURL: Self.reference]),
            fileURLs: []
        )
        let pasteable = contents.fromAnotherDevice(preview: "id_ed25519")
        #expect(pasteable.payload.representations == [PasteboardType.string: Data("id_ed25519".utf8)])
    }
}
