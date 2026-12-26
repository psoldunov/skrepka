import Foundation
import Testing

@testable import SkrepkaCore

/// What is stored for a link and for a long file list, and what it weighs.
@Suite("Capture rules for links and file lists")
struct CaptureRulesLinkTests {
    /// What Universal Clipboard leaves on a Mac for a link copied on an iPhone:
    /// the URL and nothing else.
    static let relayed = [PasteboardType.url: Data(PastePlanTests.url.utf8)]

    /// Judges a copy of the representations under a size limit.
    ///
    /// - Parameters:
    ///   - representations: The copied data, keyed by type.
    ///   - limit: The largest item the rules accept.
    /// - Returns: The rules' decision.
    private func decide(_ representations: [String: Data], limit: Int = 1024) -> CaptureDecision {
        CaptureRules(maximumItemBytes: limit).decide(
            PasteboardSnapshot(
                representations: representations,
                declaredTypes: Array(representations.keys),
                capturedAt: Date()
            ))
    }

    @Test("a lone URL is captured with its text beside it, under the identity it always had")
    func relayedLinkGainsPlainText() throws {
        let item = try #require(decide(Self.relayed).item)

        #expect(item.kind == .link)
        #expect(item.payload.data(forType: PasteboardType.string) == Self.relayed[PasteboardType.url])
        #expect(item.contentHash == PastePlanTests.urlHash)
    }

    @Test("a link that brought its own text keeps it")
    func ownTextIsKept() throws {
        let own = Data("the app's own text".utf8)
        let copied = Self.relayed.merging([PasteboardType.string: own]) { url, _ in url }

        #expect(decide(copied).item?.payload.data(forType: PasteboardType.string) == own)
    }

    /// The URL alone fits; the URL twice does not. Stored anyway, the row would
    /// be one every peer refuses, because a peer's limit is this one.
    @Test("the ceiling holds for what is stored, text included")
    func addedTextCountsAgainstTheCeiling() {
        let bytes = PastePlanTests.url.utf8.count

        #expect(decide(Self.relayed, limit: bytes) == .rejectedTooLarge(byteCount: 2 * bytes))
    }

    @Test("the file list counts toward the ceiling")
    func fileListCountsAgainstTheCeiling() throws {
        let files = try ["file:///a", "file:///b"].map { try #require(URL(string: $0)) }
        let copied = PasteboardSnapshot(
            representations: [PasteboardType.fileURL: Data("file:///a".utf8)],
            declaredTypes: [PasteboardType.fileURL],
            fileURLs: files,
            capturedAt: Date()
        )

        #expect(CaptureRules(maximumItemBytes: 27).decide(copied).item?.fileURLs == files)
        #expect(CaptureRules(maximumItemBytes: 26).decide(copied) == .rejectedTooLarge(byteCount: 27))
    }
}
