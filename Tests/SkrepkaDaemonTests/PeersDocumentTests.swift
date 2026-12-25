import Foundation
import SkrepkaIPC
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon
@testable import SkrepkaSync

/// How one peer of a session reads on the bus.
@Suite("Peers, as the bus carries them", .temporaryFolders)
struct PeersDocumentTests {
    private let mac = SyncFixtures.paired("a paired Mac", named: "BigMac")

    @Test(
        "the link's last event is spelled the way clients match on",
        arguments: [
            (LinkEvent?.none, "idle"),
            (.connecting, "connecting"),
            (.synced(learned: 0), "synced"),
            (.synced(learned: 3), "synced, learned 3"),
            (.pushed, "pushed"),
            (
                .failed(DiscoveryError.resolutionFailed(peer: "mac", reason: "a\nb")),
                "failed: "
                    + SafeText.oneLine(
                        String(describing: DiscoveryError.resolutionFailed(peer: "mac", reason: "a\nb")),
                        limit: SafeText.nameLimit)
            ),
        ] as [(LinkEvent?, String)])
    func linkStates(event: LinkEvent?, spelled: String) {
        #expect(Daemon.linkState(event) == spelled)
    }

    @Test("a paired peer carries its link, its platform and its live-push setting")
    func pairedPeer() {
        var activity = PeerActivity()
        activity.note(.synced(learned: 1), at: SyncFixtures.now)
        let document = Daemon.document(SyncFixtures.peer(mac, activity: activity))
        #expect(document.isPaired)
        #expect(document.isSighted)
        #expect(document.name == "BigMac")
        #expect(document.platform == "macos")
        #expect(document.linkState == "synced, learned 1")
        #expect(document.lastSyncedAt == SyncFixtures.now)
        #expect(document.livePush)
        #expect(document.livePushChoice == PeerDocument.LivePushChoiceName.followsPlatformDefault)
        #expect(document.livePushDefault == PeerDocument.LivePushDefaultName.on)
    }

    /// Its name is whatever anyone on the network put in a record.
    @Test("a device only in sight has no live push to explain, and a name safe to print")
    func stranger() {
        let document = Daemon.document(
            SyncFixtures.stranger("a stranger", named: "Evil\u{1B}[2J\nMac", pairingPort: 5555))
        #expect(!document.isPaired)
        #expect(document.isAcceptingPairing)
        #expect(document.name == "Evil[2J Mac")
        #expect(document.linkState == "not paired")
        #expect(!document.livePush)
        #expect(document.livePushChoice == nil)
        #expect(document.livePushDefault == nil)
    }

    // MARK: - What doctor makes of them

    @Test("doctor names an absent peer, a pairing left one-sided, and a port that was taken")
    func problems() async throws {
        var options = DaemonSettingsMemberTests.options(syncLockedOff: false)
        options.port = 7011
        let daemon = try Daemon(options: options, environment: [:])
        let deck = SyncFixtures.paired("a Deck", named: "steamdeck")
        let state = SyncFixtures.state(
            syncPort: 40123,
            peers: [SyncFixtures.peer(mac, isSighted: false)],
            problems: [.oneSidedPairing(deck.deviceID, name: "steamdeck")]
        )

        let found = await daemon.syncProblems(state, responderProblem: nil)
        #expect(found.count == 3)
        #expect(found.contains { $0.contains("not on the network right now: BigMac.") })
        #expect(found.contains { $0.contains("steamdeck") && $0.contains(PairError.oneSidedWarning) })
        #expect(found.contains { $0.contains("holds TCP port 7011") && $0.contains("40123") })
    }

    @Test("a responder that refuses is the problem, not the record it did not publish")
    func responderProblem() async throws {
        let daemon = try Daemon(
            options: DaemonSettingsMemberTests.options(syncLockedOff: false), environment: [:])
        let state = SyncFixtures.state(
            isPublished: false,
            problems: [.discovery(DiscoveryError.resolutionTimedOut(peer: "avahi"))])
        let responder = await daemon.responder(state)
        #expect(responder.name == "none")

        let found = await daemon.syncProblems(state, responderProblem: responder.problem)
        #expect(found.count == 1)
        #expect(found.first?.hasPrefix("Peer discovery or publishing is not working: ") == true)
    }
}
