import Foundation

/// Why a ``SyncSession`` could not do what it was asked.
///
/// A refusal by the peer or its certificate arrives as the ``PairingError``,
/// ``SyncTLSError`` or ``DiscoveryError`` that described it.
public enum SyncSessionError: Error, Sendable {
    /// Sync is off, or was turned off before this finished.
    case off
    case notVisible
    case notAcceptingPairing
    /// Another proposal is already waiting where this one would have to.
    case busy
    /// The proposal was answered, refused or withdrawn before this answer.
    case proposalGone
    /// The other device's user has not decided, so there is nothing to accept.
    case peerHasNotAnswered
    /// ``SyncPolicy/pairingLimit`` passed.
    case timedOut
    /// The connection to the peer's pairing port was never made.
    case unreachable(DialFailure, pairingPort: Int, syncPort: Int)
    /// The user accepted and this device could not record it, or could not tell
    /// the other device so.
    case notRecorded(any Error)
}
