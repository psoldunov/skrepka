import Foundation
import SkrepkaSync
import Testing

@testable import SkrepkaCore

/// The rows of ``PastePlanTests/plan(_:)`` that another device's file copies make.
extension PastePlanTests {
    static let two = FileBundle(files: [
        .init(name: "one.txt", bytes: Data("1".utf8)), .init(name: "two.txt", bytes: Data("2".utf8)),
    ])

    /// Names of 100 bytes, so that a cut preview holds 40 of them and part of one.
    static let longNames = numbered(1...60).map { $0 + String(repeating: "n", count: 95) }

    /// One five-byte name per number.
    static func numbered(_ range: ClosedRange<Int>) -> [String] {
        range.map { "f" + String(10_000 + $0).dropFirst() }
    }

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
            testDescription: "received files that cannot be written paste as the names in the bundle",
            kind: .file,
            held: [fileURL: foreignPath],
            bundle: FileBundle(files: [
                .init(name: "one.txt", bytes: png), .init(name: "../two.txt", bytes: png),
            ]),
            text: "one.txt",
            isForeign: true,
            expected: [[string: "one.txt\ntwo.txt"]],
            replacesRow: true
        ),
        Case(
            testDescription: "a preview that stops at the naming limit gives way to the file list",
            kind: .file,
            held: [fileURL: numbered(1...150).map { "file:///\($0)" }.joined(separator: "\r\n")],
            text: numbered(1...FileSelection.maximumNamedFiles).joined(separator: "\n"),
            isForeign: true,
            expected: [[string: numbered(1...150).joined(separator: "\n")]],
            replacesRow: true
        ),
        Case(
            testDescription: "a preview cut inside a name pastes the names before it, not the one file URL",
            kind: .file,
            held: [fileURL: "file:///\(longNames[0])"],
            text: String(longNames.joined(separator: "\n").prefix(SyncLimits.previewByteLimit)),
            isForeign: true,
            expected: [[string: longNames.prefix(40).joined(separator: "\n")]],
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
