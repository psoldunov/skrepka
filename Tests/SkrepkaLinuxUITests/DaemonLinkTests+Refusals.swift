import Foundation
import SkrepkaIPC
import Testing

@testable import SkrepkaLinuxUI

/// Which proposals the window refuses when it goes away.
extension DaemonLinkTests {
    @Test("a code this window dialled and nobody answered is refused on the way out")
    func shutdownRefusesAnUnansweredDial() async {
        let daemon = FakeSyncDaemon(document: Fixture.document([Fixture.nearby()]))
        let log = EventLog()
        let link = await Self.link(daemon, log)

        link.perform(.pair(deviceID: Fixture.deckID))
        await link.shutdown()

        let calls = await daemon.calls
        #expect(calls.contains("start confirmPairing"))
        #expect(log.all.last == .shutDown)
    }

    /// Emits `proposal` once and waits until the link has reported it, or five
    /// seconds pass. The stream buffers, so one emission reaches a watch that
    /// subscribes late.
    static func dialIn(
        _ proposal: PairingProposalDocument,
        on daemon: FakeSyncDaemon,
        log: EventLog
    ) async -> Bool {
        await daemon.emit(proposal)
        for _ in 0..<500 {
            if log.all.contains(.pairingRequested(proposal)) { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    static func refusals(on daemon: FakeSyncDaemon) async -> Int {
        await daemon.calls.filter { $0 == "start confirmPairing" }.count
    }

    /// The pairing dialog goes down with the window, and nothing else answers
    /// the peer that is waiting on it.
    @Test("a peer that dialled in and was never answered is refused on the way out")
    func shutdownRefusesAnUnansweredPeer() async {
        let daemon = FakeSyncDaemon(document: Fixture.document([Fixture.nearby()]))
        let log = EventLog()
        let link = await Self.link(daemon, log)

        #expect(await Self.dialIn(Fixture.proposal(), on: daemon, log: log))
        await link.shutdown()

        #expect(await Self.refusals(on: daemon) == 1)
        #expect(log.all.last == .shutDown)
    }

    /// One asked before this window opened, or while the signal's connection was down.
    @Test("so is one only the peer list told of")
    func shutdownRefusesAListedRequest() async {
        let daemon = FakeSyncDaemon(document: Fixture.document(pairingRequests: [Fixture.proposal()]))
        let log = EventLog()
        let link = await Self.link(daemon, log)

        link.refreshIfIdle()
        _ = await log.waitFor(1)
        await link.shutdown()

        #expect(await Self.refusals(on: daemon) == 1)
    }

    /// Answered or expired elsewhere, and the same device may since be pairing
    /// with `skrepka pair`, which this window must not refuse.
    @Test("…nor one a later read of the peer list no longer holds")
    func shutdownForgetsARequestThatIsGone() async {
        let daemon = FakeSyncDaemon(document: Fixture.document(pairingRequests: []))
        let log = EventLog()
        let link = await Self.link(daemon, log)

        #expect(await Self.dialIn(Fixture.proposal(), on: daemon, log: log))
        link.refreshIfIdle()
        _ = await log.waitFor(2)
        await link.shutdown()

        #expect(await Self.refusals(on: daemon) == 0)
    }

    @Test("…but not one that was answered, and not another client's dial")
    func shutdownLeavesAnsweredAndForeignProposals() async {
        let daemon = FakeSyncDaemon(document: Fixture.document([Fixture.nearby()]))
        let log = EventLog()
        let link = await Self.link(daemon, log)

        #expect(await Self.dialIn(Fixture.proposal(), on: daemon, log: log))
        link.perform(.answer(deviceID: Fixture.deckID, accept: true))
        let foreign = Fixture.proposal(
            Fixture.laptopID, name: "Laptop", direction: PairingProposalDocument.Direction.outgoing)
        #expect(await Self.dialIn(foreign, on: daemon, log: log))
        await link.shutdown()

        // The one confirmation is the answer itself.
        #expect(await Self.refusals(on: daemon) == 1)
        #expect(log.all.last == .shutDown)
    }

    /// Answered or replaced elsewhere since the last poll, so only the read on
    /// the way out can tell.
    @Test("the list is read again on the way out, so a request that has gone is left alone")
    func shutdownRereadsBeforeRefusing() async {
        let daemon = FakeSyncDaemon(document: Fixture.document(pairingRequests: []))
        let log = EventLog()
        let link = await Self.link(daemon, log)

        #expect(await Self.dialIn(Fixture.proposal(), on: daemon, log: log))
        await link.shutdown()

        #expect(await daemon.refused.isEmpty)
    }

    @Test("…and the request that replaced it is the one refused")
    func shutdownRefusesTheReplacement() async {
        let replacement = Fixture.proposal(Fixture.laptopID, name: "Laptop")
        let daemon = FakeSyncDaemon(document: Fixture.document(pairingRequests: [replacement]))
        let log = EventLog()
        let link = await Self.link(daemon, log)

        #expect(await Self.dialIn(Fixture.proposal(), on: daemon, log: log))
        await link.shutdown()

        #expect(await daemon.refused == [Fixture.laptopID])
    }

    @Test("a list that cannot be read leaves what the window heard standing")
    func shutdownRefusesWhenTheReadFails() async {
        let daemon = FakeSyncDaemon(document: Fixture.document(pairingRequests: []))
        await daemon.failPeers()
        let log = EventLog()
        let link = await Self.link(daemon, log)

        #expect(await Self.dialIn(Fixture.proposal(), on: daemon, log: log))
        await link.shutdown()

        #expect(await daemon.refused == [Fixture.deckID])
    }
}
