import Foundation
import SkrepkaTestSupport
import Testing

@testable import SkrepkaSync

@Suite("Presence recovery", .temporaryFolders)
struct PresenceRecoveryTests {
    /// A short-lived confirmation must not refill the retry schedule.
    @Test("Records lost immediately after confirmation back off")
    func shortLivedRecordsBackOff() async throws {
        let device = try SessionDevice("alone", on: FakeNetwork())
        try await device.session.setEnabled(true)
        try await device.when { $0.isPublished }
        await device.discovery.loseAdvertisement()
        try await device.when { !$0.isPublished }
        try await device.when { $0.isPublished }
        await device.discovery.loseAdvertisement()
        try await device.when { !$0.isPublished }
        try await Task.sleep(for: .seconds(2))
        #expect(await device.discovery.publishAttempts == 2)
        try await device.session.setEnabled(false)
    }
    /// A resolve started before a stalled browse cannot restore its old sightings.
    @Test("A stalled browse invalidates resolves still in flight")
    func stalledBrowseVoidsResolves() async throws {
        let network = FakeNetwork()
        let beta = try SessionDevice("beta", on: network)
        try await beta.session.setEnabled(true)
        try await beta.when { $0.isPublished }
        let alpha = try SessionDevice("alpha", on: network, carriesRecords: false)
        let slow = Checkpoint()
        await alpha.discovery.slowResolving(at: slow)
        try await alpha.session.setEnabled(true)
        await slow.reached()
        await alpha.discovery.receive(.stalled(.browsingStalled(reason: "responder stopped")))
        try await alpha.when { !$0.problems.isEmpty }
        await slow.open()
        try await Task.sleep(for: .milliseconds(500))
        #expect(await alpha.session.state.peer(beta.deviceID) == nil)
        try await alpha.session.setEnabled(false)
        try await beta.session.setEnabled(false)
    }

    /// Replayed sightings restore a stalled browse and duplicate arrivals remain one peer.
    @Test("ready can replay an unchanged peer more than once")
    func replayedPeerIsIdempotent() async throws {
        let (alpha, beta) = try await twoDevices()
        let peer = try #require(await alpha.session.state.peer(beta.deviceID)?.sighting?.peer)
        await alpha.discovery.receive(.stalled(.browsingStalled(reason: "network changed")))
        try await alpha.when { !$0.problems.isEmpty }
        await alpha.discovery.receive(.ready)
        await alpha.discovery.receive(.appeared(peer))
        await alpha.discovery.receive(.appeared(peer))
        try await alpha.when { $0.peer(beta.deviceID)?.sighting != nil }
        #expect(await alpha.session.state.peers.filter { $0.id == beta.deviceID }.count == 1)
        try await alpha.session.setEnabled(false)
        try await beta.session.setEnabled(false)
    }

    /// A surviving record must close its pairing window even while browsing is stalled.
    @Test("A stalled browse still updates a surviving pairing advertisement")
    func closesPairingWhileBrowsingIsStalled() async throws {
        let (alpha, beta) = try await twoDevices()
        try await beta.acceptPairing(from: alpha)
        await beta.discovery.receive(.stalled(.browsingStalled(reason: "responder stopped")))
        try await beta.when { !$0.problems.isEmpty }
        #expect(await beta.session.state.isPublished)

        await beta.session.closePairing()

        try await alpha.when {
            $0.peer(beta.deviceID)?.sighting?.advertisement.isAcceptingPairing == false
        }
        await beta.discovery.loseAdvertisement()
        try await beta.when { !$0.isPublished }
        try await alpha.session.setEnabled(false)
        try await beta.session.setEnabled(false)
    }

}
