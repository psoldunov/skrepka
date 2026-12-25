import Foundation
import SkrepkaIPC
import SkrepkaRules
import Testing

@testable import SkrepkaDaemon
@testable import SkrepkaSync

/// How one peer of a session reads on the bus.
@Suite("Peers, as the bus carries them")
struct PeersDocumentTests {
    private let mac = SyncFixtures.paired("a paired Mac", named: "BigMac")

    @Test(
        "the link's last event is spelled the way clients match on",
        arguments: [
            (LinkEvent?.none, "idle"),
            (.connecting, "connecting"),
            (.synced(learned: 0), "synced"),
            (.synced(learned: 0, changes: 3), "synced"),
            (.synced(learned: 1, changes: 3), "synced, learned 1"),
            (.synced(learned: 3), "synced, learned 3"),
            (.pushed, "pushed"),
            (.failed(SyncTLSError.handshakeTimedOut), "failed: \(LinkFailure.insecure.sentence)"),
            (.failed(ServiceRefusal(text: "a\nb")), "failed: a b"),
        ] as [(LinkEvent?, String)])
    /// Checks the legacy status spelling without counting metadata changes as learned items.
    /// - Parameters:
    ///   - event: The peer link report to display.
    ///   - spelled: The expected client-facing text.
    func linkStates(event: LinkEvent?, spelled: String) {
        #expect(Daemon.linkState(event) == spelled)
    }

    /// An error this build has no ``LinkFailure`` for.
    private struct ServiceRefusal: Error, CustomStringConvertible {
        let text: String
        var description: String { text }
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
        #expect(document.link == .up)
        #expect(document.linkState == "synced, learned 1")
        #expect(document.lastSyncedAt == SyncFixtures.now)
        #expect(document.livePush)
        #expect(document.livePushChoice == PeerDocument.LivePushChoiceName.followsPlatformDefault)
        #expect(document.livePushDefault == LivePushDefault.on.rawValue)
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
}
