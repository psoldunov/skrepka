import Foundation
import SkrepkaTestSupport
import Testing

@testable import SkrepkaCore

/// Real directories, real files and the payload that points at them.
///
/// No AppKit and no ImageIO, so this half builds on Linux and the suites that
/// only need a path — `CaptureRulesTests`, `ContentSizeTests` — run on both
/// platforms. Making a picture needs both, and lives in `Fixtures+Images.swift`.
enum Fixtures {
    /// A budget for a pass the test expects to *finish*. Looking at a
    /// selection, measuring it and walking a folder inside it each give up at
    /// a wall-clock deadline.
    ///
    /// The production budgets, `DirectorySize.deadline` and
    /// `FileSelection.deadline`, are 250 ms. The folders these tests build
    /// need a sliver of that, but the full `--parallel` run has stalled a test
    /// for over a second, and a pass handed 250 ms then reports nothing for a
    /// copy it had all but finished. Whether a pass gives up is pinned with
    /// `.zero` instead, which no amount of load makes generous. Every pass
    /// that should succeed gets a minute, which only a machine that has
    /// stopped running the test can spend.
    static let ampleDeadline: Duration = .seconds(60)

    /// An empty directory inside the running test's folder.
    ///
    /// - Returns: The directory.
    /// - Throws: The error that kept it from being created.
    static func makeDirectory() throws -> URL {
        let directory = TemporaryFolders.path("tests")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// A directory named the way an application bundle is.
    ///
    /// On macOS the file system reports it as a package, and the extension alone
    /// decides that — no `Info.plist` and no `Contents/` are needed, verified by
    /// probing `.isPackageKey` on a bare `.app` directory. Elsewhere it is an
    /// ordinary directory, which is all the callers outside `FileURLKindTests`
    /// need it to be.
    static func makePackage(named name: String) throws -> URL {
        let url = try makeDirectory().appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A file whose type is definitely not a picture, for the cases that turn on
    /// telling one from the other.
    ///
    /// Here rather than in `Fixtures+Images.swift`: it needs no imaging
    /// framework, so it is available on every platform the core tests run on.
    static func writeTextFile(_ contents: String = "hello", named name: String) throws -> URL {
        let url = try makeDirectory().appending(path: name, directoryHint: .notDirectory)
        try Data(contents.utf8).write(to: url)
        return url
    }

    /// The URLs the given strings spell, for a file list.
    ///
    /// - Parameter strings: Absolute URL strings.
    /// - Returns: One URL per string that parses, in order.
    static func files(_ strings: String...) -> [URL] {
        strings.compactMap(URL.init(string:))
    }

    /// A stored text entry, for the suites that only need a row.
    ///
    /// - Parameters:
    ///   - text: The entry's text.
    ///   - createdAt: When it was copied.
    ///   - pinned: Whether it is pinned.
    ///   - concealed: Whether its text is masked.
    ///   - id: The entry's identity.
    /// - Returns: A text entry with no source app, size or thumbnail.
    static func textRow(
        _ text: String,
        createdAt: Date = Date(),
        pinned: Bool = false,
        concealed: Bool = false,
        id: UUID = UUID()
    ) -> ClipSummary {
        ClipSummary(
            id: id,
            kind: .text,
            text: text,
            sourceBundleID: nil,
            createdAt: createdAt,
            isPinned: pinned,
            isConcealed: concealed,
            imageSize: nil,
            byteCount: nil,
            hasThumbnail: false
        )
    }

    /// A file copy as the capture rules hand it to a store: `.file`, whatever
    /// is at the end of the URL.
    ///
    /// - Parameter url: The copied file.
    /// - Returns: The item.
    static func fileCopy(of url: URL) -> ClipItem {
        ClipItem(kind: .file, text: url.lastPathComponent, payload: fileURLPayload(url))
    }

    static func fileURLPayload(_ url: URL) -> ClipPayload {
        ClipPayload(representations: [PasteboardType.fileURL: Data(url.absoluteString.utf8)])
    }
}
