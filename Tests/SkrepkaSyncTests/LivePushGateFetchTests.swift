import Foundation
import Testing

@testable import SkrepkaSync

/// Bytes fetched after a push land on the clipboard only if nothing the user
/// would expect to find there instead has happened since.
@Suite("Writing a fetched push")
struct LivePushGateFetchTests {
    private static let pushed = String(repeating: "a", count: 64)
    private static let other = String(repeating: "b", count: 64)
    private static let now = SyncFixtures.epoch

    /// Retains the observation time while a large push waits for its payload.
    @Test("Fetched bytes retain the push's original arrival time")
    func retainsOriginalArrival() {
        var gate = LivePushGate()
        gate.noteAwaitingBytes(Self.pushed, at: Self.now)
        #expect(gate.arrival(of: Self.pushed) == Self.now)
        #expect(gate.arrival(of: Self.other) == nil)
        let claimed = gate.claimFetched(Self.pushed, at: Self.now.addingTimeInterval(60))
        #expect(claimed)
        #expect(gate.arrival(of: Self.pushed) == nil)
    }

    @Test("Claimed once when nothing happened in between")
    func claimedOnce() {
        var gate = LivePushGate()
        gate.noteAwaitingBytes(Self.pushed)
        let answer1 = gate.claimFetched(Self.pushed, at: Self.now)
        #expect(answer1)
        let answer2 = gate.claimFetched(Self.pushed, at: Self.now)
        #expect(!answer2)
    }

    @Test("A claim notes the write, so the copy it causes is not pushed back")
    func claimNotesTheWrite() {
        var gate = LivePushGate()
        gate.noteAwaitingBytes(Self.pushed)
        let answer3 = gate.claimFetched(Self.pushed, at: Self.now)
        #expect(answer3)
        let answer4 = gate.admitCopy(Self.pushed, isConcealed: false, at: Self.now)
        #expect(!answer4)
    }

    @Test("A copy made here since the push wins")
    func aLocalCopyWins() {
        var gate = LivePushGate()
        gate.noteAwaitingBytes(Self.pushed)
        _ = gate.admitCopy(Self.other, isConcealed: false, at: Self.now)
        let answer5 = gate.claimFetched(Self.pushed, at: Self.now)
        #expect(!answer5)
    }

    @Test("A copy the capture rules refused still wins")
    func anUnrecordedCopyWins() {
        var gate = LivePushGate()
        gate.noteAwaitingBytes(Self.pushed)
        gate.noteUnrecordedCopy()
        let answer6 = gate.claimFetched(Self.pushed, at: Self.now)
        #expect(!answer6)
    }

    @Test("A later push written in the meantime wins")
    func aLaterPushWins() {
        var gate = LivePushGate()
        gate.noteAwaitingBytes(Self.pushed)
        gate.noteReceived(Self.other, at: Self.now)
        let answer7 = gate.claimFetched(Self.pushed, at: Self.now)
        #expect(!answer7)
    }

    /// Completes an old file's preparation after a newer peer offer arrives.
    @Test("A delayed copy cannot cancel a newer inbound offer")
    func delayedCopyPreservesTheNewerInboundOffer() {
        var gate = LivePushGate()
        let ticket = gate.noteDeferredCopy(Self.other)
        gate.noteAwaitingBytes(Self.pushed)

        let admitted = gate.admitDeferredCopy(Self.other, ticket: ticket, isConcealed: false, at: Self.now)
        let claimed = gate.claimFetched(Self.pushed, at: Self.now)
        #expect(!admitted)
        #expect(claimed)
    }

    /// The current delayed copy remains eligible and can be offered once.
    @Test("A delayed copy without an intervening event can be offered once")
    func currentDelayedCopyIsAdmittedOnce() {
        var gate = LivePushGate()
        let ticket = gate.noteDeferredCopy(Self.other)

        let admitted = gate.admitDeferredCopy(Self.other, ticket: ticket, isConcealed: false, at: Self.now)
        let repeated = gate.admitDeferredCopy(Self.other, ticket: ticket, isConcealed: false, at: Self.now)
        #expect(admitted)
        #expect(!repeated)
    }

    @Test("Only the newest push waiting for bytes may be written")
    func onlyTheNewestWaits() {
        var gate = LivePushGate()
        gate.noteAwaitingBytes(Self.pushed)
        gate.noteAwaitingBytes(Self.other)
        let answer8 = gate.claimFetched(Self.pushed, at: Self.now)
        #expect(!answer8)
        let answer9 = gate.claimFetched(Self.other, at: Self.now)
        #expect(answer9)
    }

    @Test("Bytes nobody was waiting for are not written")
    func unrequestedBytes() {
        var gate = LivePushGate()
        let answer10 = gate.claimFetched(Self.pushed, at: Self.now)
        #expect(!answer10)
    }
}
