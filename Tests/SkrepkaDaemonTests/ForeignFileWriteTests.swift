import Foundation
import SkrepkaCore
import SkrepkaSync
import Testing

@testable import SkrepkaDaemon

/// What a file row puts on this machine's clipboard — above all, that a row
/// another device recorded never hands the clipboard that device's path.
///
/// The field report this pins: a Mac file copy reached Dolphin as
/// `/Users/…/CleanShot … .png`, which does not exist on Linux.
@Suite("A file row from another device pastes as local files or as names")
struct ForeignFileWriteTests {
    static func daemon() throws -> (Daemon, URL) {
        var options = DaemonOptions()
        options.syncEnabled = false
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "skrepka-files-\(UUID().uuidString)", directoryHint: .isDirectory)
        options.dataDirectory = directory
        return (try Daemon(options: options, environment: [:]), directory)
    }

    /// Enough of a PNG for `ImageSignature` to recognise it.
    static let png = Data([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52,
    ])

    static let hash = String(repeating: "a", count: 64)
    static let macPath = "file:///Users/philipp/Desktop/CleanShot%202026.png"

    /// Builds a row from the optional bundle, kind, origin flag and content hash.
    /// Throws if the bundle cannot be encoded for storage.
    static func source(
        bundle: FileBundle?,
        kind: ClipKind = .file,
        isForeign: Bool = true,
        contentHash: String = hash
    ) throws -> WritableRow {
        let bundled = try bundle.map { [FileBundle.storageType: try $0.encoded()] } ?? [:]
        let representations = bundled.merging([PasteboardType.fileURL: Data(macPath.utf8)]) { _, url in url }
        return WritableRow(
            kind: kind,
            representations: representations,
            fileURLs: [],
            preview: "CleanShot 2026.png",
            contentHash: contentHash,
            isForeign: isForeign
        )
    }

    static func text(_ data: Data?) -> String {
        data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    /// Verifies rich and plain paste targets and the bytes written for a synced PNG.
    @Test("a picture file with its bundle pastes as a local file, in both list formats, and as the picture")
    func bundledPictureIsMaterialised() async throws {
        let (daemon, directory) = try Self.daemon()
        let bundle = FileBundle(files: [FileBundle.File(name: "CleanShot 2026.png", bytes: Self.png)])

        let write = await daemon.clipboardWrite(for: try Self.source(bundle: bundle, kind: .imageFile))
        let targets = write.targets

        let cacheRoot = directory.appending(path: "cache/files/\(Self.hash)").path
        let uriList = Self.text(targets["text/uri-list"])
        let gnome = Self.text(targets["x-special/gnome-copied-files"])
        #expect(uriList.hasPrefix("file://"))
        #expect(uriList.hasSuffix("/CleanShot%202026.png"))
        #expect(targets["text/plain;charset=utf-8"] == Data(uriList.utf8))
        #expect(write.plainTargets == ["text/plain;charset=utf-8": Data("CleanShot 2026.png".utf8)])
        #expect(URL(string: uriList)?.path.hasPrefix(cacheRoot) == true)
        #expect(gnome.hasPrefix("copy\nfile://"))
        #expect(gnome.dropFirst("copy\n".count) == Substring(uriList))
        #expect(targets["image/png"] == Self.png)
        #expect(targets.values.allSatisfy { !Self.text($0).contains("/Users/") })
        let written = try #require(write.fileURLs.first)
        #expect(try Data(contentsOf: written) == Self.png)
        #expect(write.replacesRow)
    }

    /// Verifies all three URI formats preserve bundle order.
    @Test("every file of a multi-file bundle is offered")
    func everyFileIsOffered() async throws {
        let (daemon, _) = try Self.daemon()
        let bundle = FileBundle(files: [
            FileBundle.File(name: "a.txt", bytes: Data("a".utf8)),
            FileBundle.File(name: "b.txt", bytes: Data("b".utf8)),
        ])

        let targets = await daemon.clipboardWrite(for: try Self.source(bundle: bundle)).targets

        let uriList = Self.text(targets["text/uri-list"])
        let lines = uriList.components(separatedBy: "\r\n")
        #expect(lines.count == 2)
        #expect(lines.first?.hasPrefix("file://") == true)
        #expect(lines.first?.hasSuffix("/a.txt") == true)
        #expect(lines.last?.hasPrefix("file://") == true)
        #expect(lines.last?.hasSuffix("/b.txt") == true)
        let uriText = lines.joined(separator: "\n")
        #expect(targets["text/plain;charset=utf-8"] == Data(uriText.utf8))
        #expect(targets["x-special/gnome-copied-files"] == Data("copy\n\(uriText)".utf8))
        #expect(targets["image/png"] == nil)
    }

    /// Forces the materializer to reject the cache key and checks the fallback targets.
    @Test("a file bundle that cannot be materialised offers only its names")
    func failedMaterialisationPastesNames() async throws {
        let (daemon, _) = try Self.daemon()
        let bundle = FileBundle(files: [FileBundle.File(name: "CleanShot 2026.png", bytes: Self.png)])

        let write = await daemon.clipboardWrite(for: try Self.source(bundle: bundle, contentHash: "invalid"))

        #expect(write.targets == ["text/plain;charset=utf-8": Data("CleanShot 2026.png".utf8)])
        #expect(write.plainTargets == write.targets)
    }

    @Test("a foreign file row with no bundle pastes as its names, never as the sender's path")
    func unbundledRowPastesNames() async throws {
        let (daemon, _) = try Self.daemon()

        let write = await daemon.clipboardWrite(for: try Self.source(bundle: nil))

        #expect(Array(write.targets.keys) == ["text/plain;charset=utf-8"])
        #expect(Self.text(write.targets["text/plain;charset=utf-8"]) == "CleanShot 2026.png")
        #expect(write.targets.values.allSatisfy { !Self.text($0).contains("file://") })
        #expect(write.plainTargets == write.targets)
    }

    @Test("a text row from another device never offers the file it points at", arguments: [true, false])
    func textRowKeepsOnlyLocalFileReference(isForeign: Bool) async throws {
        let (daemon, _) = try Self.daemon()
        let source = WritableRow(
            kind: .text,
            representations: [
                PasteboardType.string: Data("hi".utf8),
                PasteboardType.fileURL: Data(Self.macPath.utf8),
            ],
            fileURLs: [],
            preview: "hi",
            contentHash: Self.hash,
            isForeign: isForeign
        )

        let targets = await daemon.clipboardWrite(for: source).targets

        #expect(targets["text/plain;charset=utf-8"] == Data("hi".utf8))
        #expect((targets["text/uri-list"] == nil) == isForeign)
        #expect(targets["x-special/gnome-copied-files"] == nil)
    }

    @Test("a foreign text row holding only a file reference pastes as its preview")
    func soleReferencePastesAsPreview() async throws {
        let (daemon, _) = try Self.daemon()
        let source = WritableRow(
            kind: .text,
            representations: [PasteboardType.fileURL: Data(Self.macPath.utf8)],
            fileURLs: [],
            preview: "CleanShot 2026.png",
            contentHash: Self.hash,
            isForeign: true
        )

        let targets = await daemon.clipboardWrite(for: source).targets

        #expect(targets["text/plain;charset=utf-8"] == Data("CleanShot 2026.png".utf8))
        #expect(targets["text/uri-list"] == nil)
    }

    /// Verifies local file lists are offered without adding a plain-text target.
    @Test("a local multi-file row offers every file it names in both formats")
    func localRowOffersEveryFile() async throws {
        let (daemon, _) = try Self.daemon()
        let files = [URL(filePath: "/home/deck/a.txt"), URL(filePath: "/home/deck/b.txt")]
        let source = WritableRow(
            kind: .file,
            representations: [PasteboardType.fileURL: Data(files[0].absoluteString.utf8)],
            fileURLs: files,
            preview: "a.txt\nb.txt",
            contentHash: Self.hash,
            isForeign: false
        )

        let write = await daemon.clipboardWrite(for: source)

        let gnome = Self.text(write.targets["x-special/gnome-copied-files"])
        #expect(gnome == "copy\nfile:///home/deck/a.txt\nfile:///home/deck/b.txt")
        let uriList = Self.text(write.targets["text/uri-list"])
        #expect(uriList == "file:///home/deck/a.txt\r\nfile:///home/deck/b.txt")
        #expect(write.targets["text/plain;charset=utf-8"] == nil)
        #expect(write.replacesRow == false)
    }

    @Test("a row with no origin is local; an origin other than this device's is foreign")
    func foreignness() {
        #expect(Daemon.isForeign(origin: nil, local: "aa") == false)
        #expect(Daemon.isForeign(origin: "aa", local: "aa") == false)
        #expect(Daemon.isForeign(origin: "bb", local: "aa"))
        #expect(Daemon.isForeign(origin: "bb", local: nil))
    }
}
