import Foundation

/// A ``TrustStore`` that keeps only this device's own key, and leaves the peer
/// records to the store it holds.
///
/// Every platform splits the two halves this way and differs only in where the
/// key goes, so the peer half is written once, here. It holds no platform
/// decision: ``peers`` is whatever the conformance was given.
public protocol PeerDelegatingTrustStore: TrustStore {
    /// Where the peer records live.
    var peers: any PairedDeviceStoring { get }
}

/// Each member passes its arguments to the same member of
/// ``PeerDelegatingTrustStore/peers`` and answers, or throws, what that did.
extension PeerDelegatingTrustStore {
    /// - Returns: Every paired device.
    public func pairedPeers() async throws -> [PairedPeer] { try await peers.pairedPeers() }

    /// - Parameter deviceID: The device to look up.
    /// - Returns: Its record, or nil when it is not paired.
    public func pairedPeer(_ deviceID: SyncDeviceID) async throws -> PairedPeer? {
        try await peers.pairedPeer(deviceID)
    }

    /// - Parameter peer: The record to insert or replace.
    public func savePairedPeer(_ peer: PairedPeer) async throws {
        try await peers.savePairedPeer(peer)
    }

    /// - Parameter identity: What a paired device proved inside the tunnel.
    public func refreshPeerIdentity(_ identity: PeerIdentity) async throws {
        try await peers.refreshPeerIdentity(identity)
    }

    /// - Parameter deviceID: The device to forget, version mark included.
    public func forgetPairedPeer(_ deviceID: SyncDeviceID) async throws {
        try await peers.forgetPairedPeer(deviceID)
    }

    /// - Parameter deviceID: The device to look up.
    /// - Returns: The highest version it has offered, or nil when none is recorded.
    public func highestProtocolVersion(for deviceID: SyncDeviceID) async throws -> ProtocolVersion? {
        try await peers.highestProtocolVersion(for: deviceID)
    }

    /// - Parameters:
    ///   - version: The version the device offered.
    ///   - deviceID: The device whose mark to raise.
    public func recordProtocolVersion(
        _ version: ProtocolVersion, for deviceID: SyncDeviceID
    ) async throws {
        try await peers.recordProtocolVersion(version, for: deviceID)
    }

    /// - Parameter deviceID: The device to look up.
    /// - Returns: The user's live-push choice for it.
    public func livePushChoice(for deviceID: SyncDeviceID) async throws -> LivePushChoice {
        try await peers.livePushChoice(for: deviceID)
    }

    /// - Parameters:
    ///   - choice: The user's live-push choice.
    ///   - deviceID: The device it is for.
    public func setLivePushChoice(
        _ choice: LivePushChoice, for deviceID: SyncDeviceID
    ) async throws {
        try await peers.setLivePushChoice(choice, for: deviceID)
    }
}
