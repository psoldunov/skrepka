import Foundation
import SkrepkaSync
import Testing

@testable import SkrepkaCore

/// Everything a row can put on a clipboard, for both platforms.
@Suite("What a row puts on the clipboard")
struct PastePlanTests {
    @Test("the plan", arguments: stored + links + plain + received)
    func plan(_ paste: Case) throws {
        var representations = paste.held.mapValues { Data($0.utf8) }
        representations[FileBundle.storageType] = try paste.bundle?.encoded()
        let payload = ClipPayload(representations: representations)
        let row = PastePlan.Row(
            kind: paste.kind,
            contents: ClipContents(payload: payload, fileURLs: paste.files.compactMap(URL.init(string:))),
            text: paste.text,
            contentHash: paste.hash
                ?? ClipItem(kind: paste.kind, text: paste.text, payload: payload).contentHash,
            isForeign: paste.isForeign
        )

        let plan = PastePlan(row, style: paste.style) { _ in
            guard let written = paste.written else { throw CocoaError(.fileWriteOutOfSpace) }
            return written.compactMap(URL.init(string:))
        }

        let expected = paste.expected?.map { ClipPayload(representations: $0.mapValues { Data($0.utf8) }) }
        #expect(plan?.items == expected)
        #expect(plan == nil || plan?.replacesRow == paste.replacesRow)
    }

    @Test("a received picture pastes as the picture too")
    func receivedPicture() throws {
        let bundle = FileBundle(files: [.init(name: "shot.png", bytes: Self.png)])
        let row = PastePlan.Row(
            kind: .imageFile,
            contents: ClipContents(
                payload: ClipPayload(representations: [FileBundle.storageType: try bundle.encoded()]),
                fileURLs: []),
            text: "shot.png",
            contentHash: "hash",
            isForeign: true
        )
        let written = URL(filePath: "/cache/shot.png")

        let plan = PastePlan(row, style: .rich) { files in
            #expect(files == bundle)
            return [written]
        }

        let head = try #require(plan?.items.first)
        #expect(head.data(forType: PasteboardType.png) == Self.png)
        #expect(head.fileURL == written)
    }
}
