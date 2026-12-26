import Foundation
import SkrepkaIPC
import SkrepkaRules

@testable import SkrepkaLinuxUI

/// Documents the daemon could have sent, for the Settings window's tests.
enum SyncFixtures {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let macID = String(repeating: "ab", count: 32)
    static let deckID = String(repeating: "cd", count: 32)
    static let laptopID = String(repeating: "ef", count: 32)

    /// A paired peer.
    ///
    /// - Parameters:
    ///   - id: The device ID.
    ///   - name: The device name.
    ///   - link: The link state.
    ///   - livePush: Whether live push is on.
    ///   - choice: The live push choice.
    ///   - reason: The live push default.
    /// - Returns: The peer.
    static func paired(
        _ id: String = macID,
        name: String? = "MacBook",
        link: LinkStatus? = .up,
        livePush: Bool = true,
        choice: String? = PeerDocument.LivePushChoiceName.followsPlatformDefault,
        reason: String? = LivePushDefault.on.rawValue
    ) -> PeerDocument {
        PeerDocument(
            deviceID: id,
            fingerprint: fingerprint(id),
            name: name,
            platform: "macos",
            isPaired: true,
            isSighted: true,
            isAcceptingPairing: false,
            link: link,
            linkState: "synced",
            livePush: livePush,
            lastSyncedAt: now - 90,
            livePushChoice: choice,
            livePushDefault: reason
        )
    }

    static func nearby(
        _ id: String = deckID,
        name: String? = "Deck",
        isAccepting: Bool = true
    ) -> PeerDocument {
        PeerDocument(
            deviceID: id,
            fingerprint: fingerprint(id),
            name: name,
            platform: "linux",
            isPaired: false,
            isSighted: true,
            isAcceptingPairing: isAccepting,
            link: .idle,
            linkState: "not paired",
            livePush: false,
            lastSyncedAt: nil
        )
    }

    static func document(
        _ peers: [PeerDocument] = [],
        pairingPort: UInt16? = nil,
        pairingRequests: [PairingProposalDocument]? = nil,
        localFingerprint: String = "1A2B-3C4D-5E6F-7A8B"
    ) -> PeersDocument {
        PeersDocument(
            localDeviceID: localFingerprint.isEmpty ? "" : String(repeating: "12", count: 32),
            localFingerprint: localFingerprint,
            localName: "steamdeck",
            peers: peers,
            pairingPort: pairingPort,
            pairingRequests: pairingRequests
        )
    }

    static func proposal(
        _ id: String = deckID,
        name: String? = "Deck",
        direction: String = PairingProposalDocument.Direction.incoming,
        expiresIn seconds: TimeInterval = 120
    ) -> PairingProposalDocument {
        PairingProposalDocument(
            deviceID: id,
            fingerprint: fingerprint(id),
            name: name,
            platform: "linux",
            shortAuthString: "A3F2-91BC-D4E7-0182",
            direction: direction,
            expiresAt: now + seconds
        )
    }

    static func fingerprint(_ id: String) -> String {
        String(id.prefix(8)).uppercased()
    }

    /// A model that has read `document` once.
    static func model(_ document: PeersDocument) -> SyncModel {
        SyncModel().applying(.refreshed(document), now: now).model
    }
}
