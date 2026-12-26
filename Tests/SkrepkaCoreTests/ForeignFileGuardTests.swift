import Foundation
import SkrepkaSync
import Testing

@testable import SkrepkaCore

@Suite("Whether a foreign file row brought its files")
struct SyncedFilesStatusTests {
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
        #expect(SyncedFilesStatus.synced.rowNote == nil)
        #expect(SyncedFilesStatus.pending.rowNote == "contents not synced yet")
        #expect(SyncedFilesStatus.notSynced.rowNote == "contents not synced")
        #expect(SyncedFilesStatus.overLimit.rowNote == "contents over the sync size limit")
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
}

@Suite("The picture in a peer's file bundle")
struct BundledPictureTests {
    private static let png = FileBundle.File(name: "a.png", bytes: Fixtures.Pictures.png)

    @Test("A bundle of one picture lends its bytes to the picture's own type")
    func onePictureIsAdded() throws {
        let bundle = try FileBundle(files: [Self.png]).encoded()
        #expect(
            ForeignFileGuard.withBundledPicture([FileBundle.storageType: bundle])
                == [FileBundle.storageType: bundle, PasteboardType.png: Self.png.bytes])
    }

    @Test("A row that holds the picture, or whose bundle is not one picture, is unchanged")
    func otherRowsAreUnchanged() throws {
        let text = FileBundle.File(name: "a.txt", bytes: Data("a".utf8))
        let rows: [[String: Data]] = [
            [:],
            [
                FileBundle.storageType: try FileBundle(files: [Self.png]).encoded(),
                PasteboardType.png: Data("held".utf8),
            ],
            [FileBundle.storageType: Data("not a bundle".utf8)],
            [FileBundle.storageType: try FileBundle(files: [text]).encoded()],
            [FileBundle.storageType: try FileBundle(files: [Self.png, Self.png]).encoded()],
        ]
        for row in rows {
            #expect(ForeignFileGuard.withBundledPicture(row) == row)
        }
    }
}
