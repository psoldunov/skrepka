import Foundation
import SkrepkaSync
import Testing

@testable import SkrepkaCore

/// The table ``PastePlanTests/plan(_:)`` runs.
extension PastePlanTests {
    static let foreignPath = "file:///Users/someone/Desktop/shot.png"
    static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])
    static let url =
        "https://www.inherence.dev/admin/intent/edit/id=a2f359826b8646c2bfe117236028a5f5;type=resource"
    /// The identity a Mac gave that link, copied from both machines' stores.
    static let urlHash = "4053b993622769695e2e10baedb7349e36fce4737f0673517cffb3fbbff4d060"
    static let cached = ["file:///cache/one.txt", "file:///cache/two.txt"]
    static let string = PasteboardType.string
    static let fileURL = PasteboardType.fileURL

    struct Case: Sendable, CustomTestStringConvertible {
        let testDescription: String
        var kind = ClipKind.text
        var held: [String: String] = [:]
        var bundle: FileBundle?
        var files: [String] = []
        var text = ""
        var hash: String?
        var isForeign = false
        var style = PasteStyle.rich
        /// Where the received files land, or nil when writing them fails.
        var written: [String]?
        /// Nil when the row must be refused.
        let expected: [[String: String]]?
        var replacesRow = false
    }

    static let stored = [
        Case(
            testDescription: "text keeps its markup",
            kind: .richText,
            held: [string: "hi", PasteboardType.html: "<b>hi</b>"],
            text: "hi",
            expected: [[string: "hi", PasteboardType.html: "<b>hi</b>"]]
        ),
        Case(
            testDescription: "markup without text gains none",
            kind: .richText,
            held: [PasteboardType.html: "<b>hi</b>"],
            text: "hi",
            expected: [[PasteboardType.html: "<b>hi</b>"]]
        ),
        Case(
            testDescription: "each further local file has an item of its own",
            kind: .file,
            held: [fileURL: "file:///a", string: "a"],
            bundle: FileBundle(files: []),
            files: ["file:///b", "file:///a"],
            text: "b\na",
            expected: [[fileURL: "file:///a", string: "a"], [fileURL: "file:///b"]]
        ),
        Case(
            testDescription: "a foreign row of any kind loses its file references",
            kind: .richText,
            held: [PasteboardType.rtf: "rtf", fileURL: foreignPath, PasteboardType.url: "FILE:/etc"],
            files: ["file:///etc/passwd"],
            text: "hi",
            isForeign: true,
            expected: [[PasteboardType.rtf: "rtf"]]
        ),
        Case(
            testDescription: "a foreign row left with nothing pastes its text",
            held: [fileURL: foreignPath],
            text: "shot.png",
            isForeign: true,
            expected: [[string: "shot.png"]]
        ),
        Case(
            testDescription: "a foreign row left with nothing but a cut preview is refused",
            held: [fileURL: foreignPath],
            text: "sho",
            hash: "another",
            isForeign: true,
            expected: nil
        ),
        Case(
            testDescription: "a picture whose bytes never came is refused",
            kind: .image,
            isForeign: true,
            expected: nil
        ),
        Case(
            testDescription: "empty bytes are nothing to paste",
            kind: .image,
            held: [PasteboardType.png: ""],
            expected: nil
        ),
    ]

    static let links = [
        Case(
            testDescription: "a synced link with no bytes pastes its URL",
            kind: .link,
            text: url,
            hash: urlHash,
            isForeign: true,
            expected: [[string: url]],
            replacesRow: true
        ),
        Case(
            testDescription: "a link with only its URL gains text",
            kind: .link,
            held: [PasteboardType.url: url],
            text: url,
            expected: [[PasteboardType.url: url, string: url]],
            replacesRow: true
        ),
        Case(
            testDescription: "a link keeps the text it came with",
            kind: .link,
            held: [string: "the app's own text"],
            text: url,
            hash: urlHash,
            isForeign: true,
            expected: [[string: "the app's own text"]],
            replacesRow: true
        ),
        // The front of a longer URL opens the wrong page.
        Case(
            testDescription: "a link whose preview was cut is refused",
            kind: .link,
            text: String(url.prefix(40)),
            hash: urlHash,
            isForeign: true,
            expected: nil
        ),
    ]

    static let plain = [
        Case(
            testDescription: "plain: the text that was copied, alone",
            kind: .richText,
            held: [string: "hi", PasteboardType.html: "<b>hi</b>"],
            text: "hi",
            style: .plainText,
            expected: [[string: "hi"]]
        ),
        Case(
            testDescription: "plain: the row's text when no text was stored",
            kind: .richText,
            held: [PasteboardType.html: "<b>hi</b>"],
            text: "hi",
            style: .plainText,
            expected: [[string: "hi"]]
        ),
        Case(
            testDescription: "plain: a foreign row's text when it is whole",
            kind: .richText,
            held: [PasteboardType.html: "<b>hi</b>"],
            text: "hi",
            isForeign: true,
            style: .plainText,
            expected: [[string: "hi"]]
        ),
        Case(
            testDescription: "plain: never a cut preview",
            kind: .richText,
            held: [PasteboardType.html: "<b>hi</b>"],
            text: "h",
            hash: "another",
            isForeign: true,
            style: .plainText,
            expected: nil
        ),
        Case(
            testDescription: "plain: a picture has no text",
            kind: .image,
            held: [PasteboardType.png: "png"],
            style: .plainText,
            expected: nil
        ),
        Case(
            testDescription: "plain: a local copy's files by name",
            kind: .file,
            held: [fileURL: "file:///a%20b", string: "/a b"],
            files: ["file:///a%20b", "file:///c"],
            text: "a b\nc",
            style: .plainText,
            expected: [[string: "a b\nc"]],
            replacesRow: true
        ),
        Case(
            testDescription: "plain: a foreign copy's files by name, writing none",
            kind: .file,
            held: [fileURL: foreignPath],
            bundle: FileBundle(files: [.init(name: "shot.png", bytes: png)]),
            text: "shot.png\nother.png",
            isForeign: true,
            style: .plainText,
            expected: [[string: "shot.png\nother.png"]],
            replacesRow: true
        ),
    ]

    static let two = FileBundle(files: [
        .init(name: "one.txt", bytes: Data("1".utf8)), .init(name: "two.txt", bytes: Data("2".utf8)),
    ])

    static let received = [
        Case(
            testDescription: "received files paste as the local copies, one item each",
            kind: .file,
            held: [fileURL: foreignPath],
            bundle: two,
            text: "one.txt\ntwo.txt",
            isForeign: true,
            written: cached,
            expected: [[fileURL: cached[0], string: "one.txt\ntwo.txt"], [fileURL: cached[1]]],
            replacesRow: true
        ),
        Case(
            testDescription: "received files that cannot be written paste as names",
            kind: .file,
            held: [fileURL: foreignPath],
            bundle: two,
            text: "one.txt\ntwo.txt",
            isForeign: true,
            expected: [[string: "one.txt\ntwo.txt"]],
            replacesRow: true
        ),
        Case(
            testDescription: "received files with nowhere to go paste as names",
            kind: .file,
            held: [fileURL: foreignPath],
            bundle: two,
            text: "one.txt\ntwo.txt",
            isForeign: true,
            written: [],
            expected: [[string: "one.txt\ntwo.txt"]],
            replacesRow: true
        ),
        Case(
            testDescription: "a foreign copy without its files pastes every name",
            kind: .folder,
            held: [fileURL: foreignPath],
            text: "shot.png\nProjects",
            isForeign: true,
            expected: [[string: "shot.png\nProjects"]],
            replacesRow: true
        ),
        Case(
            testDescription: "a bundle that will not decode is no bundle",
            kind: .file,
            held: [FileBundle.storageType: "not a bundle"],
            text: "shot.png",
            isForeign: true,
            expected: [[string: "shot.png"]],
            replacesRow: true
        ),
        Case(
            testDescription: "names long enough to have been cut give way to the file list",
            kind: .file,
            held: [fileURL: "# copied\r\nfile:///a%20b.txt\r\nfile:///c.txt\r\n"],
            text: String(repeating: "n", count: SyncLimits.previewByteLimit - 10),
            isForeign: true,
            expected: [[string: "a b.txt\nc.txt"]],
            replacesRow: true
        ),
    ]
}
