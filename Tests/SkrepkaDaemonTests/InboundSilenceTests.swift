import Foundation
import Testing

@testable import SkrepkaDaemon
@testable import SkrepkaSync

/// A paired peer this device reaches, that never reaches it back — the one
/// symptom of a firewall here that this machine can see.
@Suite("Inbound silence")
struct InboundSilenceTests {
    private let now = SyncFixtures.now

    private func isSilent(
        syncedSecondsAgo seconds: TimeInterval?,
        isSighted: Bool = true,
        hasDialledIn: Bool = false
    ) -> Bool {
        var activity = PeerActivity()
        activity.firstSyncedAt = seconds.map { now.addingTimeInterval(-$0) }
        activity.hasDialledIn = hasDialledIn
        let mac = SyncFixtures.paired("a paired Mac", named: "BigMac")
        let peer = SyncFixtures.peer(mac, isSighted: isSighted, activity: activity)
        return !InboundSilence.silent(among: [peer], now: now).isEmpty
    }

    /// What a NixOS machine behind its default firewall looked like: synced
    /// with the Mac every thirty seconds, and never once dialled by it.
    @Test("A peer reached for minutes that never dialled in is silent")
    func flagsAPeerThatNeverDialledIn() {
        #expect(isSilent(syncedSecondsAgo: 240))
    }

    @Test("A peer that dialled in once is not")
    func acceptsAPeerThatDialledIn() {
        #expect(!isSilent(syncedSecondsAgo: 240, hasDialledIn: true))
    }

    /// A peer whose link was failing is still inside its sixty-second retry
    /// delay when this device first reaches it.
    @Test("A peer gets the grace period to dial in")
    func waitsOutTheGrace() {
        #expect(!isSilent(syncedSecondsAgo: InboundSilence.grace - 1))
    }

    @Test("A peer off the network, or never reached, says nothing about this firewall")
    func needsAReachablePeer() {
        #expect(!isSilent(syncedSecondsAgo: 240, isSighted: false))
        #expect(!isSilent(syncedSecondsAgo: nil))
    }

    /// A Mac that slept before its own link dialled in, and woke hours later:
    /// measured from the exchange before it slept, it would be flagged the
    /// moment it was sighted again, before its link had a chance to dial.
    @Test("A link that fails starts the peer's grace over")
    func failureRestartsTheGrace() {
        let before = now.addingTimeInterval(-3600)
        var activity = PeerActivity()
        activity.note(.synced(learned: 0), at: before)
        activity.note(.synced(learned: 0), at: before.addingTimeInterval(30))
        #expect(activity.firstSyncedAt == before)

        activity.note(.failed(CancellationError()), at: before.addingTimeInterval(60))
        #expect(activity.firstSyncedAt == nil)

        activity.note(.synced(learned: 0), at: now)
        #expect(activity.firstSyncedAt == now)
    }
}
