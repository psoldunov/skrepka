import Foundation
import SkrepkaSync
import SkrepkaTestSupport
import Testing

@testable import SkrepkaCore

@Suite("Telling a copied picture file from any other file, without decoding it", .temporaryFolders)
struct ImageFileProbeTests {
    typealias Pictures = Fixtures.Pictures

    static func copy(of urls: [URL], bundle: FileBundle? = nil) throws -> ClipItem {
        var representations = Fixtures.fileURLPayload(try #require(urls.first)).representations
        if let bundle { representations[FileBundle.storageType] = try bundle.encoded() }
        return ClipItem(
            kind: .file,
            text: urls.map(\.lastPathComponent).joined(separator: "\n"),
            payload: ClipPayload(representations: representations),
            fileURLs: urls
        )
    }

    /// Without the production deadline, which a loaded machine can overrun.
    static func refining(_ item: ClipItem) async -> ClipItem {
        await ImageFileProbe.refining(item, deadline: Fixtures.ampleDeadline)
    }

    @Test("a copied picture file becomes an image file, sized from its header, under the same hash")
    func pictureOnDisk() async throws {
        let url = try Pictures.write(Pictures.webPLossless, named: "sticker.webp")
        let copy = try Self.copy(of: [url])

        let refined = await Self.refining(copy)
        #expect(refined.kind == .imageFile)
        #expect(refined.imageSize == ClipItem.ImageSize(width: 3, height: 2))
        #expect(refined.contentHash == copy.contentHash)
        #expect(refined.id == copy.id)
        #expect(refined.fileURLs == copy.fileURLs)
    }

    @Test("a portrait photo is sized the way it is shown")
    func rotatedPhoto() async throws {
        let url = try Pictures.write(Pictures.jpegRotatedRight, named: "IMG_0001.jpg")
        let refined = await Self.refining(try Self.copy(of: [url]))
        #expect(refined.imageSize == ClipItem.ImageSize(width: 2, height: 3))
    }

    @Test("the bundle read at the copy is the evidence, not the file as it is now")
    func bundleWins() async throws {
        let url = try Pictures.write(Pictures.gif, named: "loop.gif")
        let copy = try Self.copy(
            of: [url], bundle: FileBundle(files: [FileBundle.File(name: "loop.gif", bytes: Pictures.gif)]))
        // Overwritten after the copy: the bundle still holds the picture.
        try Data("no longer a picture".utf8).write(to: url)

        #expect(await Self.refining(copy).kind == .imageFile)

        // And the other way round: a bundle that is not a picture settles it,
        // whatever the path holds now.
        let text = try Self.copy(
            of: [url],
            bundle: FileBundle(files: [FileBundle.File(name: "loop.gif", bytes: Data("text".utf8))]))
        try Pictures.gif.write(to: url)
        #expect(await Self.refining(text).kind == .file)
    }

    /// Checks that a mixed selection is a file and an unavailable path keeps its original kind.
    @Test("a mixed selection reads as files and a missing path keeps its kind")
    func mixedOrMissing() async throws {
        let document = try Fixtures.writeTextFile(named: "notes.txt")
        let picture = try Pictures.write(Pictures.png, named: "one.png")
        let mixed = try Self.copy(of: [picture, document])
        #expect(await Self.refining(mixed).kind == .file)

        let folder = try Fixtures.makeDirectory()
        let missing = folder.appending(path: "gone.png")
        #expect(await Self.refining(try Self.copy(of: [missing])).kind == .file)
    }

    /// Checks homogeneous selections and the absence of a single-picture size for a stack.
    @Test("three PNGs read as images and two directories read as folders")
    func homogeneousSelections() async throws {
        let pictures = try ["one.png", "two.png", "three.png"].map {
            try Pictures.write(Pictures.png, named: $0)
        }
        let copy = try Self.copy(of: pictures)
        let refined = await Self.refining(copy)
        #expect(refined.kind == .imageFile)
        #expect(refined.imageSize == nil)
        #expect(refined.contentHash == copy.contentHash)
        #expect(refined.fileURLs == pictures)

        let directories = try [Fixtures.makeDirectory(), Fixtures.makeDirectory()]
        #expect(await Self.refining(try Self.copy(of: directories)).kind == .folder)
    }

    #if os(Linux)
        /// Checks that re-copying a directory selection corrects a row captured by an older daemon.
        @Test("Re-copy corrects an old Files label on a directory selection")
        func recopyCorrectsFolderLabel() async throws {
            let store = try SQLiteHistoryStore(location: nil)
            let directories = try [Fixtures.makeDirectory(), Fixtures.makeDirectory()]
            let oldCopy = try Self.copy(of: directories)
            try #require(await store.capture(oldCopy))
            let refined = await Self.refining(oldCopy)
            try #require(await store.capture(refined))
            let rows = try await store.summaries()
            #expect(rows.map { PickerRow($0).typeLabel } == ["2 Folders"])
        }

        /// Checks that Linux uses the bytes of a file to identify its kind.
        @Test("Linux recognizes a PNG without an extension")
        func imageSignatureOnly() async throws {
            let picture = try Pictures.write(Pictures.png, named: "image")
            let fake = try Fixtures.writeTextFile(named: "fake.png")
            #expect(await Self.refining(try Self.copy(of: [picture, picture])).kind == .imageFile)
            #expect(await Self.refining(try Self.copy(of: [picture, fake])).kind == .file)
        }
    #endif

    @Test("only a copy the capture rules called a file is looked at")
    func otherKindsUntouched() async throws {
        let url = try Pictures.write(Pictures.png, named: "shot.png")
        let concealed = ClipItem(
            kind: .file, text: "shot.png", payload: Fixtures.fileURLPayload(url), isConcealed: true)
        #expect(await Self.refining(concealed).kind == .file)

        let text = ClipItem(kind: .text, text: url.path, payload: ClipPayload(representations: [:]))
        #expect(await Self.refining(text) == text)
    }

    @Test("the picture a row names is read back whole, within the limit, and nothing else is")
    func pictureAtURL() async throws {
        let url = try Pictures.write(Pictures.bmp, named: "icon.bmp")
        #expect(
            await ImageFileProbe.picture(atFileURL: url, limit: 1024) == .picture(.bmp, Pictures.bmp))
        #expect(await ImageFileProbe.picture(atFileURL: url, limit: 16) == .tooLarge)

        let document = try Fixtures.writeTextFile(named: "notes.txt")
        #expect(await ImageFileProbe.picture(atFileURL: document, limit: 1024) == .unavailable)
        let missing = document.deletingLastPathComponent().appending(path: "gone.png")
        #expect(await ImageFileProbe.picture(atFileURL: missing, limit: 1024) == .unavailable)
        let remote = try #require(URL(string: "https://example.com/shot.png"))
        #expect(await ImageFileProbe.picture(atFileURL: remote, limit: 1024) == .unavailable)
    }

    @Test("a bundle's one file is its picture in any format a row can show")
    func bundledPicture() throws {
        let gif = try FileBundle(files: [FileBundle.File(name: "loop.gif", bytes: Pictures.gif)]).encoded()
        let picture = try #require(ImageFileProbe.bundledPicture(in: [FileBundle.storageType: gif]))
        #expect(picture.header.format == .gif)
        #expect(picture.bytes == Pictures.gif)

        let two = try FileBundle(files: [
            FileBundle.File(name: "a.gif", bytes: Pictures.gif),
            FileBundle.File(name: "b.gif", bytes: Pictures.gif),
        ]).encoded()
        #expect(ImageFileProbe.bundledPicture(in: [FileBundle.storageType: two]) == nil)
        #expect(ImageFileProbe.bundledPicture(in: [FileBundle.storageType: Data("junk".utf8)]) == nil)
        #expect(ImageFileProbe.bundledPicture(in: [:]) == nil)
    }
}
