import Foundation
import SkrepkaCore
import SkrepkaSync
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon

/// What a file row puts on this machine's clipboard — above all, that a row
/// another device recorded never hands the clipboard that device's path.
///
/// The field report this pins: a Mac file copy reached Dolphin as
/// `/Users/…/CleanShot … .png`, which does not exist on Linux.
@Suite("A file row from another device pastes as local files or as names", .temporaryFolders)
struct ForeignFileWriteTests {
    /// A daemon with sync off, its data in the test's folder.
    ///
    /// - Returns: The daemon, not started, and its data directory.
    /// - Throws: What `Daemon.init` throws.
    static func daemon() throws -> (Daemon, URL) {
        var options = DaemonOptions()
        options.syncEnabled = false
        let directory = TemporaryFolders.path("files")
        options.dataDirectory = directory
        let daemon = try Daemon(options: options, environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        return (daemon, directory)
    }

    /// Enough of a PNG for `ImageSignature` to recognise it.
    static let png = Data([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52,
    ])

    static let hash = String(repeating: "a", count: 64)
    static let macPath = "file:///Users/philipp/Desktop/CleanShot%202026.png"

    static func row(bundle: FileBundle, contentHash: String = hash) throws -> PastePlan.Row {
        PastePlan.Row(
            kind: .file,
            contents: ClipContents(
                payload: ClipPayload(representations: [
                    PasteboardType.fileURL: Data(macPath.utf8), FileBundle.storageType: try bundle.encoded(),
                ]),
                fileURLs: []
            ),
            text: bundle.files.map(\.name).joined(separator: "\n"),
            contentHash: contentHash,
            isForeign: true
        )
    }

    /// The targets a row offers, its files written through the daemon's cache.
    static func targets(for row: PastePlan.Row, from daemon: Daemon) async throws -> [String: Data] {
        LinuxClipboardWriter.targets(for: try #require(await daemon.pastePlan(for: row, style: .rich)))
    }

    static func text(_ data: Data?) -> String {
        data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    @Test("a picture file with its bundle pastes as a local file, in both list formats, and as the picture")
    func bundledPictureIsMaterialised() async throws {
        let (daemon, directory) = try Self.daemon()
        let bundle = FileBundle(files: [FileBundle.File(name: "CleanShot 2026.png", bytes: Self.png)])

        let targets = try await Self.targets(for: Self.row(bundle: bundle), from: daemon)

        let cacheRoot = directory.appending(path: "cache/files/\(Self.hash)").path
        let uriList = Self.text(targets["text/uri-list"])
        let written = try #require(URL(string: uriList))
        #expect(written.path.hasPrefix(cacheRoot))
        #expect(written.lastPathComponent == "CleanShot 2026.png")
        #expect(try Data(contentsOf: written) == Self.png)
        #expect(Self.text(targets["text/plain;charset=utf-8"]) == uriList)
        #expect(Self.text(targets["x-special/gnome-copied-files"]) == "copy\n\(uriList)")
        #expect(targets["image/png"] == Self.png)
        #expect(targets.values.allSatisfy { !Self.text($0).contains("/Users/") })
    }

    @Test("every file of a multi-file bundle is offered, in order")
    func everyFileIsOffered() async throws {
        let (daemon, _) = try Self.daemon()
        let bundle = FileBundle(files: [
            FileBundle.File(name: "a.txt", bytes: Data("a".utf8)),
            FileBundle.File(name: "b.txt", bytes: Data("b".utf8)),
        ])

        let targets = try await Self.targets(for: Self.row(bundle: bundle), from: daemon)

        let uris = Self.text(targets["text/uri-list"]).components(separatedBy: "\r\n")
        #expect(uris.compactMap { URL(string: $0)?.lastPathComponent } == ["a.txt", "b.txt"])
        #expect(Self.text(targets["text/plain;charset=utf-8"]) == uris.joined(separator: "\n"))
        #expect(
            Self.text(targets["x-special/gnome-copied-files"]) == "copy\n" + uris.joined(separator: "\n"))
    }

    @Test("a file bundle that cannot be materialised offers only its names")
    func failedMaterialisationPastesNames() async throws {
        let (daemon, _) = try Self.daemon()
        let bundle = FileBundle(files: [FileBundle.File(name: "CleanShot 2026.png", bytes: Self.png)])

        let targets = try await Self.targets(
            for: Self.row(bundle: bundle, contentHash: "invalid"), from: daemon)

        #expect(targets == ["text/plain;charset=utf-8": Data("CleanShot 2026.png".utf8)])
    }

    /// What a paired Mac says about the row it pushes.
    ///
    /// - Parameters:
    ///   - kind: The row's kind, in the sender's spelling.
    ///   - preview: The row's text.
    /// - Returns: The description.
    private static func pushed(kind: String, preview: String) -> SyncClipMeta {
        let sender = SyncDeviceID(certificateDER: Data("a paired Mac".utf8))
        return SyncClipMeta(
            contentHash: hash,
            kind: kind,
            preview: preview,
            createdAt: Date(),
            isPinned: LWWRegister(value: false, timestamp: Date(), deviceID: sender),
            originDeviceID: sender,
            representations: []
        )
    }

    @Test("a pushed kind this build does not know is handed over as text, without the sender's path")
    func pushedUnknownKindIsText() async throws {
        let (daemon, _) = try Self.daemon()
        let targets = await daemon.handoffTargets(
            Self.pushed(kind: "hologram", preview: "a hologram"),
            payloads: [
                RepresentationKey(canonical: "text/uri-list", origin: "public.file-url"):
                    Data(Self.macPath.utf8),
                RepresentationKey(
                    canonical: "text/plain;charset=utf-8", origin: PasteboardType.string):
                    Data("a hologram".utf8),
            ])
        #expect(targets == ["text/plain;charset=utf-8": Data("a hologram".utf8)])
    }

    @Test("a pushed file copy is handed over as local files, not the sender's path")
    func pushedFileIsMaterialised() async throws {
        let (daemon, _) = try Self.daemon()
        let bundle = FileBundle(files: [FileBundle.File(name: "shot.png", bytes: Self.png)])

        let targets = await daemon.handoffTargets(
            Self.pushed(kind: ClipKind.file.rawValue, preview: "shot.png"),
            payloads: [
                FileBundle.key: try bundle.encoded(),
                RepresentationKey(canonical: "text/uri-list", origin: "public.file-url"):
                    Data(Self.macPath.utf8),
            ])

        #expect(Self.text(targets["x-special/gnome-copied-files"]).hasPrefix("copy\nfile://"))
        #expect(targets.values.allSatisfy { !Self.text($0).contains("/Users/") })
        #expect(targets["image/png"] == Self.png)
    }
}
