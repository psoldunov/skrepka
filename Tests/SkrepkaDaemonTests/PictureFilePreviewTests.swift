import Foundation
import SkrepkaCore
import SkrepkaIPC
import SkrepkaSync
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon

/// A picture copied in a file manager, as the picker sees it: an Image row with
/// a preview, drawn from the copy's bundle, or from the file itself when there
/// is no bundle — and never from a path another device named.
@Suite("Previews of copied picture files", .temporaryFolders, .timeLimit(.minutes(1)))
struct PictureFilePreviewTests {
    /// A 3 × 2 PNG written by ImageMagick; `SkrepkaCoreTests` has the rest of
    /// the formats.
    static let png =
        Data(
            base64Encoded:
                "iVBORw0KGgoAAAANSUhEUgAAAAMAAAACCAIAAAASFvFNAAAAEElEQVQI12P8zwAFTDAGAwATKQEDO7FpHgAAAABJRU5ErkJggg=="
        )
        ?? Data()

    /// A 3 × 2 GIF, from the same encoder.
    static let gif =
        Data(base64Encoded: "R0lGODlhAwACAPAAAP8AAAAAACH5BAAAAAAALAAAAAADAAIAAAIChF8AOw==") ?? Data()

    /// Submits a file and waits until its row is stored.
    /// - Parameters:
    ///   - file: The copied file's URL.
    ///   - daemon: The daemon that stores the copy.
    /// - Returns: Whether the submission was accepted.
    static func submitCopy(of file: URL, to daemon: Daemon) async -> Bool {
        await submitCopy(of: [file], to: daemon)
    }

    /// Submits ordered files as one copy and waits until its row is stored.
    /// - Parameters:
    ///   - files: The copied file URLs, in clipboard order.
    ///   - daemon: The daemon that stores the copy.
    /// - Returns: Whether the submission was accepted.
    static func submitCopy(of files: [URL], to daemon: Daemon) async -> Bool {
        let uriList = files.map(\.absoluteString).joined(separator: "\r\n")
        return await daemon.submitAndWaitForHistory(
            SubmitRequest(representations: [
                "text/uri-list": Data(uriList.utf8).base64EncodedString()
            ])
        ).ok
    }

    /// Checks that a local layer reads the current file at its stored index, even with a held bundle.
    @Test("local layers use the current on-disk bytes even with a bundle")
    func layersReadCurrentLocalFiles() async throws {
        let (daemon, directory) = try ForeignFileWriteTests.daemon()
        let notes = directory.appending(path: "notes.txt")
        let gif = directory.appending(path: "loop.gif")
        try Data("notes".utf8).write(to: notes)
        try Self.gif.write(to: gif)
        #expect(await Self.submitCopy(of: [notes, gif], to: daemon))
        try Self.png.write(to: gif)

        let clip = try #require(await daemon.historyDocument(limit: 0).clips.first)
        #expect(clip.representations.contains(FileBundle.canonicalKey))
        let selector = ClipSelector.hash(clip.contentHash)
        let first = await daemon.previewLayer(selector, index: 0, maxBytes: 0)
        #expect(first.bytes == nil)
        #expect(!first.detail.isEmpty)
        let second = await daemon.previewLayer(selector, index: 1, maxBytes: 0)
        #expect(second.contentHash == clip.contentHash)
        #expect(second.mediaType == "image/png")
        #expect(second.bytes == Self.png)
        #expect(await daemon.previewLayer(selector, index: 2, maxBytes: 0).bytes == nil)
        let limited = await daemon.previewLayer(selector, index: 1, maxBytes: 8)
        #expect(limited.bytes == nil)
        #expect(limited.detail == "too large to preview")
        try FileManager.default.removeItem(at: gif)
        #expect(await daemon.previewLayer(selector, index: 1, maxBytes: 0).bytes == nil)
    }

    /// Verifies on-disk layer lookup and the limit on how many files can be drawn.
    @Test("local layers without a bundle use their own paths up to the stack limit")
    func layersFromDisk() async throws {
        let (daemon, directory) = try ForeignFileWriteTests.daemon()
        #expect(await daemon.applySettings(SettingsPatch(maximumFileSyncBytes: 0)).ok)
        let files = (0...FileSelection.maximumStackedIcons).map {
            directory.appending(path: "picture-\($0).png")
        }
        for file in files { try Self.png.write(to: file) }
        try Self.gif.write(to: files[1])
        #expect(await Self.submitCopy(of: files, to: daemon))

        let clip = try #require(await daemon.historyDocument(limit: 0).clips.first)
        let selector = ClipSelector.hash(clip.contentHash)
        #expect(await daemon.previewLayer(selector, index: 0, maxBytes: 0).bytes == Self.png)
        #expect(await daemon.previewLayer(selector, index: 1, maxBytes: 0).bytes == Self.gif)
        let outside = await daemon.previewLayer(
            selector, index: UInt32(FileSelection.maximumStackedIcons), maxBytes: 0)
        #expect(outside.bytes == nil)
        #expect(!outside.detail.isEmpty)
    }

    /// Checks the live-push metadata for a generic re-copy of a stored picture selection.
    @Test("a live push uses the stored picture kind and selection count")
    func repeatedCopyPushesStoredPictureKind() async throws {
        let (daemon, directory) = try ForeignFileWriteTests.daemon()
        let files = [directory.appending(path: "shot.png"), directory.appending(path: "loop.gif")]
        let payload = ClipPayload(representations: ["public.file-url": Data(files[0].absoluteString.utf8)])
        let picture = ClipItem(kind: .imageFile, text: "2 pictures", payload: payload, fileURLs: files)
        let repeatCopy = ClipItem(kind: .file, text: "2 pictures", payload: payload, fileURLs: files)
        try #require(picture.contentHash == repeatCopy.contentHash)
        try #require(await daemon.store.capture(picture))
        try #require(await daemon.store.capture(repeatCopy))

        let device = try #require(SyncDeviceID(hex: FileSyncDocumentTests.peer))
        let stored = try #require(await daemon.store.livePushSummary(for: repeatCopy))
        let meta = try #require(repeatCopy.livePush(storedAs: stored, from: device)).meta
        #expect(meta.kind == ClipKind.imageFile.rawValue)
        #expect(meta.fileCount == 2)
    }

    /// Checks that a foreign selection takes its layers from the held bundle in bundle order.
    @Test("foreign layers use the indexed bundle file and enforce the byte cap")
    func layersFromForeignBundle() async throws {
        let (daemon, _) = try ForeignFileWriteTests.daemon()
        let hash = String(repeating: "8", count: 64)
        let bundle = FileBundle(files: [
            FileBundle.File(name: "shot.png", bytes: Self.png),
            FileBundle.File(name: "loop.gif", bytes: Self.gif),
        ])
        let payloads = [FileBundle.key: try bundle.encoded()]
        try await daemon.store.capture(
            try FileSyncDocumentTests.fileMeta(hash: hash, withBundle: true), payloads: payloads)

        let selector = ClipSelector.hash(hash)
        #expect(await daemon.previewLayer(selector, index: 0, maxBytes: 0).bytes == Self.png)
        #expect(await daemon.previewLayer(selector, index: 1, maxBytes: 0).bytes == Self.gif)
        #expect(await daemon.previewLayer(selector, index: 2, maxBytes: 0).bytes == nil)
        let limited = await daemon.previewLayer(selector, index: 1, maxBytes: 8)
        #expect(limited.bytes == nil)
        #expect(limited.byteCount == Self.gif.count)
        #expect(limited.detail == "too large to preview")
    }

    @Test("a picture file copied here is an Image with its size, previewed from the copy's bundle")
    func previewedFromBundle() async throws {
        let (daemon, directory) = try ForeignFileWriteTests.daemon()
        let file = directory.appending(path: "shot.png")
        try Self.png.write(to: file)
        #expect(await Self.submitCopy(of: file, to: daemon))

        let clip = try #require(await daemon.historyDocument(limit: 0).clips.first)
        #expect(clip.kind == ClipKind.imageFile.rawValue)
        #expect(clip.imageWidth == 3)
        #expect(clip.imageHeight == 2)
        #expect(clip.hasPreview)

        // Deleted after the copy: the bundle is the picture as it was copied.
        try FileManager.default.removeItem(at: file)
        let preview = await daemon.preview(.hash(clip.contentHash), maxBytes: 0)
        #expect(preview.mediaType == "image/png")
        #expect(preview.bytes == Self.png)
    }

    @Test("with file sync off, the picture is read off disk when the row is drawn")
    func previewedFromDisk() async throws {
        let (daemon, directory) = try ForeignFileWriteTests.daemon()
        #expect(await daemon.applySettings(SettingsPatch(maximumFileSyncBytes: 0)).ok)
        let file = directory.appending(path: "loop.gif")
        try Self.gif.write(to: file)
        #expect(await Self.submitCopy(of: file, to: daemon))

        let entry = try #require(try await daemon.store.listing().first)
        #expect(!entry.localRepresentationTypes.contains(FileBundle.storageType))
        let clip = try #require(await daemon.historyDocument(limit: 0).clips.first)
        #expect(clip.kind == ClipKind.imageFile.rawValue)
        #expect(clip.hasPreview)

        let preview = await daemon.preview(.hash(clip.contentHash), maxBytes: 0)
        #expect(preview.mediaType == "image/gif")
        #expect(preview.bytes == Self.gif)

        #expect(await daemon.preview(.hash(clip.contentHash), maxBytes: 8).detail == "too large to preview")

        try FileManager.default.removeItem(at: file)
        let gone = await daemon.preview(.hash(clip.contentHash), maxBytes: 0)
        #expect(gone.bytes == nil)
        #expect(gone.detail == "the copied picture is gone or can no longer be read")
    }

    @Test("a copied document is still a file, with no preview")
    func documentIsNotAPicture() async throws {
        let (daemon, directory) = try ForeignFileWriteTests.daemon()
        let file = directory.appending(path: "notes.png")
        try Data("a text file wearing a picture's name".utf8).write(to: file)
        #expect(await Self.submitCopy(of: file, to: daemon))

        let clip = try #require(await daemon.historyDocument(limit: 0).clips.first)
        #expect(clip.kind == ClipKind.file.rawValue)
        #expect(!clip.hasPreview)
    }

    @Test("a peer's picture file without its bundle is never read from this machine's disk")
    func foreignPathIsNeverRead() async throws {
        let (daemon, directory) = try ForeignFileWriteTests.daemon()
        // A picture really is at the path the peer names — which is exactly
        // the file this must not draw.
        let file = directory.appending(path: "shot.png")
        try Self.png.write(to: file)
        let device = try #require(SyncDeviceID(hex: FileSyncDocumentTests.peer))
        let stamp = Date()
        let hash = String(repeating: "6", count: 64)
        let key = RepresentationKey(canonical: "text/uri-list", origin: "public.file-url")
        let meta = SyncClipMeta(
            contentHash: hash,
            kind: ClipKind.imageFile.rawValue,
            preview: "shot.png",
            createdAt: stamp,
            isPinned: LWWRegister(value: false, timestamp: stamp, deviceID: device),
            originDeviceID: device,
            representations: [
                RepresentationDescriptor(key: key, byteCount: 64),
                RepresentationDescriptor(key: FileBundle.key, byteCount: 128),
            ]
        )
        try await daemon.store.capture(meta, payloads: [key: Data(file.absoluteString.utf8)])

        let clip = try #require(await daemon.historyDocument(limit: 0).clips.first { $0.contentHash == hash })
        #expect(!clip.hasPreview)
        #expect(await daemon.preview(.hash(hash), maxBytes: 0).bytes == nil)
        let layer = await daemon.previewLayer(.hash(hash), index: 0, maxBytes: 0)
        #expect(layer.bytes == nil)
        #expect(!layer.detail.isEmpty)
    }

    @Test("a peer's GIF file previews from its bundle")
    func syncedGIFPreviews() async throws {
        let (daemon, _) = try ForeignFileWriteTests.daemon()
        let hash = String(repeating: "7", count: 64)
        let bundle = FileBundle(files: [FileBundle.File(name: "loop.gif", bytes: Self.gif)])
        let encoded = try bundle.encoded()
        let payloads = FileSyncDocumentTests.uriPayload.merging([FileBundle.key: encoded]) { held, _ in held }
        try await daemon.store.capture(
            try FileSyncDocumentTests.fileMeta(hash: hash, withBundle: true), payloads: payloads)

        let clip = try #require(await daemon.historyDocument(limit: 0).clips.first)
        #expect(clip.kind == ClipKind.imageFile.rawValue)
        #expect(clip.hasPreview)
        let preview = await daemon.preview(.hash(hash), maxBytes: 0)
        #expect(preview.mediaType == "image/gif")
        #expect(preview.bytes == Self.gif)
        let layer = await daemon.previewLayer(.hash(hash), index: 0, maxBytes: 0)
        #expect(layer.mediaType == "image/gif")
        #expect(layer.bytes == Self.gif)
    }
}
