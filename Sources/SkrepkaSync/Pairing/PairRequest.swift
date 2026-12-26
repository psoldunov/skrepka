import Foundation

/// What a device asks for on first contact, as carried in a `pairRequest`.
///
/// A type rather than five associated values on the message case, so the fields
/// travel together: ``PairingSession/proposal(for:presentedCertificateDER:now:)``
/// checks three of them against each other — and ``certificateDER`` against the
/// certificate the tunnel actually presented — and a caller that had to restate
/// the list could restate it wrongly.
///
/// ``deviceID`` is claimed as well as derivable from ``certificateDER``. The
/// receiver derives it again and refuses a mismatch, which is what stops a peer
/// from announcing an identity whose private key it does not hold.
struct PairRequest: Sendable, Hashable {
    let deviceID: SyncDeviceID
    let deviceName: String
    let platform: PeerPlatform
    let certificateDER: Data
    /// Normalised to millisecond precision by the wire layer; compared against
    /// the receiver's clock under ``SyncLimits/pairingFreshnessWindow``.
    let pairedAt: Date
}
