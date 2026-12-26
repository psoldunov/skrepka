import Foundation
import SkrepkaSync

/// The paired-peer half of ``ProbeStore``, mirroring `HistoryStore+Pairing`
/// method for method.
///
/// Split from the history for the same reason it is split on the real stores:
/// the peer record is pinning material and the clipping is content, and only one
/// of the two is a secret worth thinking about.
extension ProbeStore: PairedDeviceStoring {
    /// Every paired peer held.
    ///
    /// - Returns: The readable records, oldest pairing first.
    public func pairedPeers() -> [PairedPeer] {
        contents.peers.values.compactMap(Self.peer(from:)).sorted { $0.pairedAt < $1.pairedAt }
    }

    /// One paired peer.
    ///
    /// - Parameter deviceID: The peer to look up.
    /// - Returns: Its record, or nil when it is not paired or the row is unreadable.
    public func pairedPeer(_ deviceID: SyncDeviceID) -> PairedPeer? {
        contents.peers[deviceID.hex].flatMap(Self.peer(from:))
    }

    /// Inserts or replaces the record, leaving the two per-peer facts beside it
    /// alone.
    ///
    /// Re-pairing must reset neither the anti-downgrade mark nor the live-push
    /// choice: forcing one re-pair would otherwise be enough to erase the first,
    /// and silently re-enable the second.
    ///
    /// - Parameter peer: The record to store.
    /// - Throws: When the store cannot be written.
    public func savePairedPeer(_ peer: PairedPeer) throws {
        let held = contents.peers[peer.deviceID.hex]
        contents.peers[peer.deviceID.hex] = StoredPeer(
            certificateDER: peer.certificateDER,
            deviceName: peer.deviceName,
            platform: peer.platform.rawValue,
            pairedAt: peer.pairedAt,
            highestProtocolSeen: held?.highestProtocolSeen,
            livePushChoice: held?.livePushChoice
        )
        try save()
    }

    /// Updates the name and platform of a paired peer; an unknown one is ignored.
    ///
    /// - Parameter identity: What the peer now says about itself.
    /// - Throws: When the store cannot be written.
    public func refreshPeerIdentity(_ identity: PeerIdentity) throws {
        guard var peer = contents.peers[identity.deviceID.hex] else { return }
        peer.deviceName = identity.deviceName
        peer.platform = identity.platform.rawValue
        contents.peers[identity.deviceID.hex] = peer
        try save()
    }

    /// Drops a peer's record.
    ///
    /// - Parameter deviceID: The peer to forget.
    /// - Throws: When the store cannot be written.
    public func forgetPairedPeer(_ deviceID: SyncDeviceID) throws {
        contents.peers[deviceID.hex] = nil
        try save()
    }

    /// The anti-downgrade mark held for a peer.
    ///
    /// - Parameter deviceID: The peer to look up.
    /// - Returns: The highest version seen, or nil when none is recorded.
    public func highestProtocolVersion(for deviceID: SyncDeviceID) -> ProtocolVersion? {
        contents.peers[deviceID.hex]?.highestProtocolSeen.map(ProtocolVersion.init(rawValue:))
    }

    /// Raises the mark when `version` is higher, and never lowers it.
    ///
    /// - Parameters:
    ///   - version: The version just seen.
    ///   - deviceID: The peer it came from.
    /// - Throws: When the store cannot be written.
    public func recordProtocolVersion(_ version: ProtocolVersion, for deviceID: SyncDeviceID) throws {
        guard var peer = contents.peers[deviceID.hex] else { return }
        guard (peer.highestProtocolSeen ?? Int.min) < version.rawValue else { return }
        peer.highestProtocolSeen = version.rawValue
        contents.peers[deviceID.hex] = peer
        try save()
    }

    /// The user's live-push choice for a peer.
    ///
    /// - Parameter deviceID: The peer to look up.
    /// - Returns: The stored choice, or the default one when none is stored.
    public func livePushChoice(for deviceID: SyncDeviceID) -> LivePushChoice {
        LivePushChoice(storedValue: contents.peers[deviceID.hex]?.livePushChoice)
    }

    /// Records the user's live-push choice; an unknown peer is ignored.
    ///
    /// - Parameters:
    ///   - choice: The choice to store.
    ///   - deviceID: The peer it applies to.
    /// - Throws: When the store cannot be written.
    public func setLivePushChoice(_ choice: LivePushChoice, for deviceID: SyncDeviceID) throws {
        guard var peer = contents.peers[deviceID.hex] else { return }
        peer.livePushChoice = choice.storedValue
        contents.peers[deviceID.hex] = peer
        try save()
    }

    /// A row whose stored identifier disagrees with its stored certificate names
    /// no peer, and there is no repair for that: substituting either half would
    /// authenticate a device on the strength of the other.
    private static func peer(from stored: StoredPeer) -> PairedPeer? {
        PairedPeer(
            certificateDER: stored.certificateDER,
            deviceName: stored.deviceName,
            platform: PeerPlatform(wireValue: stored.platform),
            pairedAt: stored.pairedAt
        )
    }
}
