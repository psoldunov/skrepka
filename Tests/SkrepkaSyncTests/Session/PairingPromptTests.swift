import Foundation
import Testing

@testable import SkrepkaSync

@Suite("PairingPrompt")
struct PairingPromptTests {
    @Test("A proposal that ends unanswered stays up and says so")
    func withdrawn() {
        var prompt = PairingPrompt()
        let asked = proposal(.incoming)
        prompt.follow(state([asked]))
        #expect(prompt.canAccept)

        prompt.follow(state([]))
        #expect(prompt.proposal == asked)
        #expect(prompt.ending == .withdrawn)
        #expect(!prompt.canAccept)
        let answerable = prompt.close()
        #expect(answerable == nil)
        #expect(prompt.proposal == nil)
    }

    @Test("An answered proposal does not come back with a late state")
    func closed() {
        var prompt = PairingPrompt()
        let asked = proposal(.incoming)
        prompt.follow(state([asked]))
        let answerable = prompt.close()
        #expect(answerable == asked)

        prompt.follow(state([asked]))
        #expect(prompt.proposal == nil)
        let next = proposal(.incoming)
        prompt.follow(state([next]))
        #expect(prompt.proposal == next)
    }

    @Test("A failed dial gives its reason, whichever arrives first", arguments: [true, false])
    func failed(stateFirst: Bool) {
        var prompt = PairingPrompt()
        let made = proposal(.outgoing, .waitingForPeer)
        prompt.follow(state([made]))
        #expect(!prompt.canAccept)

        if stateFirst { prompt.follow(state([])) }
        let isShown = prompt.fail(made.deviceID, because: "No answer.")
        #expect(isShown)
        prompt.follow(state([made]))
        prompt.follow(state([]))
        #expect(prompt.ending == .failed(reason: "No answer."))
    }

    @Test("A failure of something not on screen is left to its caller")
    func failedUnseen() {
        var prompt = PairingPrompt()
        var isShown = prompt.fail(SyncFixtures.deviceA, because: "No answer.")
        #expect(!isShown)
        let asked = proposal(.incoming)
        prompt.follow(state([asked]))
        isShown = prompt.fail(asked.deviceID, because: "No answer.")
        #expect(!isShown)
        #expect(prompt.canAccept)
    }

    @Test("Turning sync off closes it without a word")
    func off() {
        var prompt = PairingPrompt()
        prompt.follow(state([proposal(.incoming)]))
        prompt.follow(state([], isOn: false))
        #expect(prompt.proposal == nil)
        #expect(prompt.ending == nil)
    }

    private func proposal(
        _ direction: SyncProposal.Direction,
        _ stage: SyncProposal.Stage = .awaitingAnswer
    ) -> SyncProposal {
        SyncProposal(
            id: UUID(),
            deviceID: SyncFixtures.deviceB,
            name: "Deck",
            platform: .linux,
            code: "A3F2-91BC-D4E7-0182",
            direction: direction,
            stage: stage
        )
    }

    private func state(_ proposals: [SyncProposal], isOn: Bool = true) -> SyncState {
        SyncState(
            deviceID: isOn ? SyncFixtures.deviceA : nil,
            syncPort: nil,
            isPublished: false,
            window: nil,
            peers: [],
            proposals: proposals,
            problems: []
        )
    }
}

@Suite("The order peers are listed in")
struct PeerOrderTests {
    @Test("Paired devices first, then by name whatever its case")
    func order() {
        let peers = [
            peer("alpha", paired: false), peer("Zulu", paired: true),
            peer("Bravo", paired: false), peer("mike", paired: true),
        ]
        #expect(peers.pairedFirst.map(\.name) == ["mike", "Zulu", "alpha", "Bravo"])
    }

    @Test("Two devices of one name keep their places")
    func sameName() {
        let peers = [peer("Mac", paired: true), peer("Mac", paired: true, key: "other")]
        #expect(peers.pairedFirst.map(\.id) == Array(peers.reversed()).pairedFirst.map(\.id))
    }

    private func peer(_ name: String, paired: Bool, key: String = "") -> SyncPeer {
        let certificate = Data((name + key).utf8)
        let record = PairedPeer(
            certificateDER: certificate, deviceName: name, platform: .linux, pairedAt: .now)
        return SyncPeer(
            id: record.deviceID,
            paired: paired ? record : nil,
            sighting: paired ? nil : sighting(of: name, as: record.deviceID),
            livePush: LivePushSetting(local: .macos, remote: .linux)
        )
    }

    private func sighting(of name: String, as deviceID: SyncDeviceID) -> PeerSighting {
        let advertisement = PeerAdvertisement(
            deviceID: deviceID,
            displayName: name,
            platform: .linux,
            protocolVersion: .current
        )
        let peer = DiscoveredPeer(
            instanceName: name,
            serviceType: "_skrepka._tcp",
            domain: "local.",
            interfaceIndex: nil,
            advertisement: .read(advertisement)
        )
        return PeerSighting(peer: peer, advertisement: advertisement)
    }
}
