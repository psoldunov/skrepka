import Foundation
import Testing

@testable import SkrepkaSync

/// What a merge plan still writes when the rows it was made for have moved on.
@Suite("History rules, applying a plan")
struct HistoryRulesPlanTests {
    typealias Rules = HistoryRulesTests
    private static let hash = Rules.hash

    private static func writes(
        _ actions: [MergeAction], held: ClipState? = nil, deletion: Tombstone? = nil
    ) -> [HistoryWrite] {
        HistoryRules.writes(
            for: actions,
            clips: held.map { [hash: $0] } ?? [:],
            tombstones: deletion.map { [hash: $0] } ?? [:],
            localDeviceID: Rules.here,
            now: Rules.now
        )
    }

    @Test("An insert is dropped when the row is held, deleted or concealed")
    func insertAdmission() {
        let offer = Rules.offer()
        #expect(Self.writes([.insert(offer)]) == [.insert(offer)])
        #expect(Self.writes([.insert(offer)], held: Rules.copy()).isEmpty)
        #expect(Self.writes([.insert(offer)], held: Rules.copy(concealed: true)).isEmpty)
        #expect(Self.writes([.insert(offer)], deletion: Rules.deletion(at: Rules.now)).isEmpty)
        #expect(Self.writes([.insert(Rules.offer(concealed: true))]).isEmpty)
    }

    @Test("A date only moves forward")
    func bumpOnlyMovesForward() {
        let held = Rules.copy()
        var newer = held
        newer.createdAt = Rules.at(1)
        #expect(
            Self.writes([.bumpCreatedAt(contentHash: Self.hash, to: Rules.at(1))], held: held)
                == [.update(contentHash: Self.hash, to: newer)])
        for offset in [0.0, -1] {
            #expect(
                Self.writes([.bumpCreatedAt(contentHash: Self.hash, to: Rules.at(offset))], held: held)
                    .isEmpty)
        }
        #expect(Self.writes([.bumpCreatedAt(contentHash: Self.hash, to: Rules.at(1))]).isEmpty)
    }

    @Test("A pin from before pins were dated beats a default nobody chose, whichever device is greater")
    func undatedPin() {
        var pinned = Rules.copy()
        pinned.isPinned = true
        for (author, other) in [(Rules.here, Rules.peer), (Rules.peer, Rules.here)] {
            let pin = pinned.pin(writtenBy: author)
            #expect(pin.merged(with: Rules.copy(at: Rules.at(5)).pin(writtenBy: other)) == pin)
        }
    }

    @Test("A pin is adopted whole, unless the row holds a newer one")
    func pinComparison() throws {
        let register = LWWRegister(value: true, timestamp: Rules.now, deviceID: Rules.peer)
        let action = MergeAction.applyPin(contentHash: Self.hash, register: register)
        var older = Rules.copy()
        older.pinnedAt = Rules.at(-1)
        older.pinnedBy = Rules.here.hex
        // The first was never pinned, so even a register older than the row wins.
        for held in [Rules.copy(at: Rules.at(5)), older] {
            var pinned = held
            pinned.isPinned = true
            pinned.pinnedAt = Rules.now
            pinned.pinnedBy = Rules.peer.hex
            #expect(Self.writes([action], held: held) == [.update(contentHash: Self.hash, to: pinned)])
            #expect(Self.writes([action], held: pinned).isEmpty)
        }
        var newer = older
        newer.pinnedAt = Rules.at(1)
        #expect(Self.writes([action], held: newer).isEmpty)
    }

    @Test("A deletion spares a row copied again since")
    func guardedDelete() {
        let action = MergeAction.deleteLocally(contentHash: Self.hash)
        let deleted = [HistoryWrite.delete(contentHash: Self.hash)]
        #expect(Self.writes([action], held: Rules.copy()) == deleted)
        #expect(Self.writes([action], held: Rules.copy(), deletion: Rules.deletion(at: Rules.now)) == deleted)
        #expect(Self.writes([action], held: Rules.copy(), deletion: Rules.deletion(at: Rules.at(-1))).isEmpty)
        #expect(Self.writes([action]).isEmpty)
    }

    @Test("A tombstone folds into the one held, and is dropped only once expired")
    func tombstones() {
        let early = Rules.deletion(at: Rules.at(-1))
        let late = Rules.deletion(at: Rules.now)
        #expect(Self.writes([.recordTombstone(late)], deletion: early) == [.recordTombstone(late)])
        #expect(Self.writes([.recordTombstone(early)], deletion: late).isEmpty)

        let drop = MergeAction.dropTombstone(contentHash: Self.hash)
        let expired = Rules.deletion(at: Rules.at(-SyncLimits.tombstoneRetention))
        #expect(Self.writes([drop], deletion: expired) == [.dropTombstone(contentHash: Self.hash)])
        #expect(Self.writes([drop], deletion: late).isEmpty)
        #expect(Self.writes([drop]).isEmpty)
    }

    /// Stores look rows up once per batch, so the rules have to carry each
    /// write forward.
    @Test("An action sees the writes before it")
    func actionsSeeEarlierWrites() {
        let offer = Rules.offer()
        var bumped = ClipState(offer)
        bumped.createdAt = Rules.at(1)
        #expect(
            Self.writes([.insert(offer), .bumpCreatedAt(contentHash: Self.hash, to: Rules.at(1))])
                == [.insert(offer), .update(contentHash: Self.hash, to: bumped)])

        // The tombstone the plan records is what tells the delete it is stale.
        let old = Rules.deletion(at: Rules.at(-1))
        #expect(
            Self.writes([.recordTombstone(old), .deleteLocally(contentHash: Self.hash)], held: Rules.copy())
                == [.recordTombstone(old)])
        #expect(
            Self.writes([.recordTombstone(Rules.deletion(at: Rules.now)), .insert(offer)])
                == [.recordTombstone(Rules.deletion(at: Rules.now))])
    }
}
