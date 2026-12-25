import Foundation
import SkrepkaIPC
import Testing

@testable import SkrepkaLinuxUI

/// When the picker asks the daemon for a row's picture again, and when it does
/// not.
struct PreviewRequestsTests {
    /// A list of single pictures, hashed by their place in it.
    ///
    /// - Parameter count: How many.
    /// - Returns: The rows.
    private func pictures(_ count: Int) -> [ClipDocument] {
        (0..<count).map { index in
            ClipDocument(
                contentHash: "\(index)",
                preview: "",
                kind: "image",
                isPinned: false,
                createdAt: Date(timeIntervalSince1970: 0),
                byteCount: nil,
                representations: [],
                hasPreview: true)
        }
    }

    /// Whether `requests` would ask for the one picture of a one-row list.
    private func asks(_ requests: PreviewRequests, isCached: Bool = false) -> Bool {
        !requests.next(for: pictures(1), inView: 0..<1, isCached: { _ in isCached }).isEmpty
    }

    @Test("the pictures asked for are those in view first, wherever the list is scrolled to")
    func followsTheView() {
        let next = PreviewRequests().next(for: pictures(200), inView: 25..<34, isCached: { _ in false })
        #expect(next.map(\.hash) == ["25", "26", "27", "28", "29", "30"])
    }

    @Test("as answers come in it goes on to a few rows either side of the view, and stops there")
    func leadsTheView() {
        var requests = PreviewRequests()
        var asked: [String] = []
        while true {
            let next = requests.next(for: pictures(200), inView: 25..<34, isCached: asked.contains)
            guard !next.isEmpty else { break }
            asked += next.map(\.key)
            requests = next.reduce(requests) { $0.asking($1.key).answered($1.key, .decoded) }
        }
        #expect(asked == (Array(25..<40) + (19..<25).reversed()).map(String.init))
    }

    @Test("a fling down the list never leaves more than six requests waiting")
    func boundsWhatIsWaiting() {
        let first = PreviewRequests().next(for: pictures(200), inView: 0..<9, isCached: { _ in false })
        let asked = first.reduce(PreviewRequests()) { $0.asking($1.key) }
        #expect(asked.next(for: pictures(200), inView: 150..<159, isCached: { _ in false }).isEmpty)
        let answered = asked.answered(first[0].key, .decoded)
        let next = answered.next(for: pictures(200), inView: 150..<159, isCached: { _ in false })
        #expect(next.map(\.hash) == ["150"])
    }

    @Test("a picture is asked for once while its answer is outstanding, even across a reopening")
    func askedOnce() {
        #expect(asks(PreviewRequests()))
        #expect(!asks(PreviewRequests().asking("0")))
        #expect(!asks(PreviewRequests().asking("0").reopened()))
    }

    @Test("an answer with no picture is asked for again when the picker next opens, and not before")
    func noPictureIsRetriedOnReopen() {
        let answered = PreviewRequests().asking("0").answered("0", .noPicture)
        #expect(!asks(answered))
        #expect(asks(answered.reopened()))
        #expect(asks(answered.reopened().asking("0").answered("0", .noPicture).reopened()))
    }

    @Test("bytes that would not decode are never asked for again")
    func undecodableIsSettled() {
        #expect(!asks(PreviewRequests().asking("0").answered("0", .undecodable).reopened()))
    }

    @Test("a decoded picture is left to the thumbnail cache, so an evicted one is asked for again")
    func decodedIsForgotten() {
        let decoded = PreviewRequests().asking("0").answered("0", .decoded)
        #expect(!asks(decoded, isCached: true))
        #expect(asks(decoded))
    }

    @Test(
        "a stack waits at the first pending layer and closes the gap left by a failed one",
        arguments: [
            ([], [], []),
            ([1, 2], [], []),
            ([1, 2], [0], [1, 2]),
            ([0, 2], [], [0]),
            ([0, 2], [1], [0, 2]),
            ([2], [0], []),
            ([0, 1, 2], [], [0, 1, 2]),
            ([], [0, 1, 2], []),
        ] as [([UInt32], [UInt32], [UInt32])])
    func drawable(loaded: [UInt32], failed: [UInt32], drawn: [UInt32]) {
        let targets = (0..<3).map { PreviewTarget(hash: "s", layer: $0) }
        let cache = Dictionary(uniqueKeysWithValues: loaded.map { (targets[Int($0)].key, $0) })
        let requests = failed.reduce(PreviewRequests()) {
            $0.answered(targets[Int($1)].key, .noPicture)
        }
        #expect(requests.drawable(targets, cached: { cache[$0] }) == drawn)
    }

    @Test("an answer is read from the document and whether its bytes decoded")
    func answerFromDocument() {
        let picture = PreviewDocument.picture(Data([1, 2, 3]), mediaType: "image/png", contentHash: "a")
        let none = PreviewDocument.unavailable("the copied picture is gone", contentHash: "a")
        #expect(PreviewRequests.Answer(picture, decoded: true) == .decoded)
        #expect(PreviewRequests.Answer(picture, decoded: false) == .undecodable)
        #expect(PreviewRequests.Answer(none, decoded: false) == .noPicture)
    }
}

/// The link's half: a preview the daemon never answered is still reported, so
/// the controller can mark it for another try.
struct PickerLinkPreviewFailureTests {
    struct Unreachable: Error {}

    @Test(
        "a preview request that cannot reach the daemon is reported as a preview with no picture",
        .timeLimit(.minutes(1)))
    func unreachableIsReported() async throws {
        let (events, sink) = AsyncStream<PickerEvent>.makeStream()
        let link = PickerLink(connect: { throw Unreachable() }, report: { sink.yield($0) })
        await link.start(retryingAfter: .milliseconds(50))
        link.preview(PreviewTarget(hash: "abc"))

        var reported: PreviewDocument?
        for await event in events {
            guard case .preview(let target, let document) = event, target.hash == "abc" else { continue }
            reported = document
            break
        }
        await link.shutdown()

        let document = try #require(reported)
        #expect(document.bytes == nil)
        #expect(document.contentHash == "abc")
    }
}
