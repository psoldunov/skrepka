import Foundation
import SkrepkaSync

/// Paired peers this device reaches, and that never reach it.
///
/// The one sign of a firewall on this machine that this machine can see. Such
/// a firewall drops inbound connections before any socket exists, so the daemon
/// hears nothing at all — but every paired peer runs a link of its own that
/// dials this device, and retries at least once a minute while that fails
/// (`PeerLink.retryDelays`). A peer this device has been exchanging with for
/// minutes that has never once dialled in is being stopped on the way in.
///
/// It costs one direction, and quietly. This device's own exchanges still pull
/// the peer's history every thirty seconds, so the peer list reads "synced";
/// what stops is everything the peer *sends*, live push above all.
enum InboundSilence {
    /// How long after this device's first exchange with a peer — the first
    /// since its link last failed — the peer gets to dial in before its
    /// silence counts.
    ///
    /// A peer whose link had been failing waits out its longest retry delay,
    /// sixty seconds, before a ten-second connect timeout; three minutes is two
    /// of those rounds and then some.
    static let grace: TimeInterval = 180

    /// The peers that are on the network, that this device has been exchanging
    /// with for at least ``grace``, and that have not dialled in once.
    static func silent(among peers: [SyncPeer], now: Date) -> [SyncPeer] {
        peers.filter { peer in
            guard peer.sighting != nil, !peer.activity.hasDialledIn,
                let first = peer.activity.firstSyncedAt
            else { return false }
            return now.timeIntervalSince(first) >= grace
        }
    }
}
