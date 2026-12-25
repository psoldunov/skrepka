import Foundation
import Testing

@testable import SkrepkaSync

@Suite("Clip state")
struct ClipStateTests {
    typealias Rules = HistoryRulesTests

    enum Fact: Sendable {
        case hasPinAuthor, hasFiles, identityUnknown
    }

    /// One stored file row, and whose it is.
    struct Row: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let origin: SyncDeviceID?
        let facts: Set<Fact>
        let isForeign: Bool

        init(_ name: String, _ origin: SyncDeviceID?, _ facts: Set<Fact> = [], isForeign: Bool) {
            testDescription = name
            self.origin = origin
            self.facts = facts
            self.isForeign = isForeign
        }
    }

    @Test(
        "A row is foreign unless it can only have been recorded here",
        arguments: [
            Row("no origin", nil, isForeign: false),
            Row("ours", Rules.here, isForeign: false),
            Row("ours, pinned", Rules.here, [.hasPinAuthor, .hasFiles], isForeign: false),
            Row("a peer claiming to be us", Rules.here, [.hasPinAuthor], isForeign: true),
            Row("a peer's", Rules.peer, [.hasPinAuthor], isForeign: true),
            Row("a peer's, copied again here", Rules.peer, [.hasPinAuthor, .hasFiles], isForeign: true),
            Row("ours, identity unknown", Rules.here, [.hasFiles, .identityUnknown], isForeign: false),
            Row(
                "a peer's, identity unknown", Rules.peer, [.hasPinAuthor, .identityUnknown], isForeign: true),
        ])
    func foreignness(row: Row) {
        var clip = Rules.copy(kind: "file", files: row.facts.contains(.hasFiles) ? ["file:///a"] : nil)
        clip.originDeviceID = row.origin?.hex
        clip.pinnedBy = row.facts.contains(.hasPinAuthor) ? Rules.peer.hex : nil
        let local = row.facts.contains(.identityUnknown) ? nil : Rules.here.hex
        #expect(clip.isForeign(to: local) == row.isForeign)
    }

    @Test("An offer survives becoming a row and being offered again")
    func offerRoundTrips() {
        let offer = Rules.offer(kind: "file", fileCount: 3)
        let restored = ClipState(offer).meta(
            contentHash: offer.contentHash,
            representations: offer.representations,
            localDeviceID: Rules.here
        )
        #expect(restored == offer)
    }

    @Test("A row that names no device is described as this one's, pinned when it was made")
    func anonymousRowIsThisDevices() {
        var clip = Rules.copy()
        clip.originDeviceID = nil
        let meta = clip.meta(contentHash: Rules.hash, representations: [], localDeviceID: Rules.here)
        #expect(meta.originDeviceID == Rules.here)
        #expect(meta.isPinned == LWWRegister(value: false, timestamp: clip.createdAt, deviceID: Rules.here))
    }
}
