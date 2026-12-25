import Foundation
import NIOCore
import NIOSSL
import SkrepkaRules
import Testing

@testable import SkrepkaSync

@Suite("Why a link failed")
struct LinkFailureTests {
    private static let mac = SyncDeviceID(certificateDER: Data("a Mac".utf8))
    private static let deck = SyncDeviceID(certificateDER: Data("a Deck".utf8))

    @Test(
        "each error a link ends with is told apart as far as a user can act on it",
        arguments: [
            (ChannelError.connectTimeout(.seconds(10)), .noAnswer),
            (SyncTLSError.unpinnedCertificate(mac), .identityChanged),
            (SyncTLSError.handshakeTimedOut, .insecure),
            (PairingError.reachedTheWrongPeer(expected: mac, reached: deck), .wrongDevice),
            (
                PairingError.protocolDowngrade(
                    offered: ProtocolVersion(rawValue: 1), remembered: ProtocolVersion(rawValue: 2)),
                .olderProtocol
            ),
            (DiscoveryError.localNetworkDenied, .localNetworkDenied),
            (DiscoveryError.resolutionTimedOut(peer: "mac"), .notFound),
            (NIOSSLError.uncleanShutdown, .insecure),
            (CancellationError(), .other),
        ] as [(any Error, LinkFailure)])
    func classification(error: any Error, failure: LinkFailure) {
        var activity = PeerActivity()
        activity.note(.failed(error), at: Date())
        #expect(activity.linkStatus == .failed(failure))
    }

    @Test("a link is up from the moment it connects")
    func upStates() {
        let events: [(LinkEvent, LinkStatus)] = [
            (.connecting, .connecting), (.synced(learned: 2), .up), (.pushed, .up),
        ]
        #expect(PeerActivity().linkStatus == .idle)
        for (event, status) in events {
            var activity = PeerActivity()
            activity.note(event, at: Date())
            #expect(activity.linkStatus == status)
        }
    }
}
