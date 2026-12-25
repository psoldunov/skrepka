import Foundation
import SkrepkaSync
import Testing

@testable import SkrepkaCore

/// What a second copy, made here or offered by a peer, changes on a row the
/// store already holds. `HistoryRulesTests` covers the decisions; these cover
/// what each engine hands the rules and does with the answer.
extension HistoryStoringTests {
    private static let folderHash = String(repeating: "f", count: 64)

    @Test("A peer's picture never relabels a folder", arguments: HistoryStoreEngine.all)
    func pictureLeavesAFolderAlone(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        try await store.applyRemote([.insert(Self.fileMeta(hash: Self.folderHash, kind: .folder))])
        let bundle = try Self.pictureBundle()

        let offer = Self.fileMeta(hash: Self.folderHash, bundle: bundle)
        try await store.capture(offer, payloads: [Self.bundleDescriptorKey: bundle])

        let row = try #require(try await store.summaries().first)
        #expect(row.kind == .folder)
        #expect(row.imageSize == nil)
        #expect(!row.hasThumbnail)
    }

    /// Held bytes are never replaced, so a picture that was not stored proves
    /// nothing about the file the row holds.
    @Test("A picture the row did not take in never relabels it", arguments: HistoryStoreEngine.all)
    func refusedPictureLeavesTheRowAlone(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        let url = try Fixtures.writeTextFile("contents", named: "note.txt")
        let item = await FileBundleReader.attachingBundle(
            to: ClipItem(kind: .file, text: "note.txt", payload: Fixtures.fileURLPayload(url)))
        #expect(await store.capture(item))
        let bundle = try Self.pictureBundle()

        let offer = Self.fileMeta(hash: item.contentHash, bundle: bundle)
        try await store.capture(offer, payloads: [Self.bundleDescriptorKey: bundle])

        let row = try #require(try await store.summaries().first)
        #expect(row.kind == .file)
        #expect(row.imageSize == nil)
        let held = try await store.payload(for: item.contentHash, key: Self.bundleDescriptorKey)
        #expect(held == item.payload.data(forType: FileBundle.storageType))
    }

    @Test("A file row sent with the picture itself reads as an image", arguments: HistoryStoreEngine.all)
    func inlinePictureIsAnImage(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        let picture = try Self.picture(width: 12, height: 8)
        let key = RepresentationKey(canonical: "image/png", origin: PasteboardType.png)
        try await store.capture(Self.fileMeta(hash: Self.folderHash), payloads: [key: picture])

        let row = try #require(try await store.summaries().first)
        #expect(row.kind == .imageFile)
        #expect(row.imageSize == ClipItem.ImageSize(width: 12, height: 8))
    }

    /// No header names a GIF's size to a renderer that draws none, and the row
    /// is still an image.
    @Test("A peer's GIF file is an image on every platform", arguments: HistoryStoreEngine.all)
    func syncedGIFIsAnImage(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        let bundle = try FileBundle(
            files: [FileBundle.File(name: "loop.gif", bytes: Fixtures.Pictures.gif)]
        ).encoded()
        let offer = Self.fileMeta(hash: Self.folderHash, bundle: bundle)
        try await store.capture(offer, payloads: [Self.bundleDescriptorKey: bundle])

        let row = try #require(try await store.summaries().first)
        #expect(row.kind == .imageFile)
        #expect(row.imageSize == ClipItem.ImageSize(width: 3, height: 2))
    }

    @Test("Bytes a peer sent without listing them are kept and offered", arguments: HistoryStoreEngine.all)
    func unlistedBytesAreKept(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        let meta = EngineFixtures.meta("listed")
        let rich = Data("{\\rtf1 listed}".utf8)
        try await store.capture(meta, payloads: [EngineFixtures.richTextKey: rich])

        #expect(try await store.payload(for: meta.contentHash, key: EngineFixtures.richTextKey) == rich)
        let offered = try #require(try await store.syncIndex(since: nil).first)
        #expect(
            offered.representations
                == [RepresentationDescriptor(key: EngineFixtures.richTextKey, byteCount: rich.count)])
    }

    @Test(
        "The index reports the size of the bytes held, not the size claimed",
        arguments: HistoryStoreEngine.all)
    func indexReportsTheHeldSize(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        let meta = EngineFixtures.meta("claimed")
        try await store.capture(meta, payloads: [EngineFixtures.plainTextKey: Data("four".utf8)])

        let offered = try #require(try await store.syncIndex(since: nil).first)
        #expect(offered.representations.map(\.byteCount) == [4])
    }

    /// The same URL names a picture, then a folder. The disk answered both
    /// times, so the row follows it. No extension, which would make the folder
    /// a package.
    @Test("A repeat copy follows what the disk now says", arguments: HistoryStoreEngine.all)
    func repeatCopyFollowsTheDisk(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        let url = try Fixtures.Pictures.write(Fixtures.Pictures.png, named: "shot")
        // A new item each time: on Darwin a `URL` caches what it read of its file.
        let copy = { ClipItem(kind: .file, text: "shot", payload: Fixtures.fileURLPayload(url)) }
        #expect(await store.capture(await ImageFileProbe.refining(copy())))
        #expect(try await store.summaries().first?.kind == .imageFile)

        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        #expect(await store.capture(await ImageFileProbe.refining(copy())))

        let kinds = try await store.summaries().map(\.kind)
        #expect(kinds == [.folder])
    }

    private static func pictureBundle() throws -> Data {
        try FileBundle(
            files: [FileBundle.File(name: "shot.png", bytes: try picture(width: 12, height: 8))]
        ).encoded()
    }
}
