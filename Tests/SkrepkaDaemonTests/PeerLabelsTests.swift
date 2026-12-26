import Foundation
import Testing

@testable import SkrepkaDaemon
@testable import SkrepkaSync

/// How `skrepka doctor` and the Status pane name a paired device: by the name
/// the Sync pane shows for it, not by a fingerprint that tells a person nothing.
@Suite("Peer labels")
struct PeerLabelsTests {
    private func peer(_ seed: String, named name: String) -> SyncPeer {
        SyncFixtures.peer(SyncFixtures.paired(seed, named: name), isSighted: false)
    }

    @Test("A device with no name at all falls back to its fingerprint")
    func fallsBackToTheFingerprint() {
        for name in ["", "\u{1B}"] {
            let nameless = peer("a nameless peer", named: name)
            #expect(PeerLabels.labels(for: [nameless]) == [nameless.id.fingerprint])
        }
    }

    @Test("A name is one line of printable text")
    func sanitisesTheName() {
        #expect(PeerLabels.labels(for: [peer("a rude peer", named: "Evil\u{1B}[2J\nMac")]) == ["Evil[2J Mac"])
    }

    /// Two Macs both called "MacBook Pro" would otherwise read as one device
    /// listed twice.
    @Test("Devices that share a name are told apart by fingerprint, in a steady order")
    func disambiguatesDuplicates() {
        let deck = peer("a paired Deck", named: "steamdeck")
        let mac = peer("a paired Mac", named: "BigMac")
        let twin = peer("the other Mac", named: "BigMac")
        #expect(
            PeerLabels.labels(for: [deck, mac, twin])
                == [mac, twin].map { "BigMac (\($0.id.fingerprint))" }.sorted() + ["steamdeck"])
    }
}
