import Foundation

@testable import SkrepkaSync

/// A ``TrustStore`` that keeps everything in memory and forgets it on exit.
///
/// An actor, so the two connections of a loopback test can share one without a
/// lock.
actor InMemoryTrustStore: TrustStore {
    private var identity: DeviceCertificate?
    private var peers: [SyncDeviceID: PairedPeer] = [:]
    private var protocolMarks: [SyncDeviceID: ProtocolVersion] = [:]
    private var livePushChoices: [SyncDeviceID: LivePushChoice] = [:]

    /// - Parameter identity: an identity to start with. Passing one is what
    ///   lets a test use a fixture certificate instead of paying for key
    ///   generation; passing nil generates on first use, like a real store.
    init(identity: DeviceCertificate? = nil) {
        self.identity = identity
    }

    func localIdentity() throws -> DeviceCertificate {
        if let identity { return identity }
        let generated = try DeviceCertificate.generate()
        identity = generated
        return generated
    }

    func pairedPeers() -> [PairedPeer] {
        peers.values.sorted { $0.deviceID < $1.deviceID }
    }

    func pairedPeer(_ deviceID: SyncDeviceID) -> PairedPeer? {
        peers[deviceID]
    }

    func savePairedPeer(_ peer: PairedPeer) {
        peers[peer.deviceID] = peer
    }

    func refreshPeerIdentity(_ identity: PeerIdentity) {
        guard let held = peers[identity.deviceID] else { return }
        peers[identity.deviceID] = PairedPeer(
            certificateDER: held.certificateDER,
            deviceName: identity.deviceName,
            platform: identity.platform,
            pairedAt: held.pairedAt
        )
    }

    func forgetPairedPeer(_ deviceID: SyncDeviceID) {
        peers[deviceID] = nil
        protocolMarks[deviceID] = nil
        livePushChoices[deviceID] = nil
    }

    func highestProtocolVersion(for deviceID: SyncDeviceID) -> ProtocolVersion? {
        protocolMarks[deviceID]
    }

    func recordProtocolVersion(_ version: ProtocolVersion, for deviceID: SyncDeviceID) {
        protocolMarks[deviceID] = max(protocolMarks[deviceID] ?? version, version)
    }

    func livePushChoice(for deviceID: SyncDeviceID) -> LivePushChoice {
        livePushChoices[deviceID] ?? .followsPlatformDefault
    }

    /// Does nothing for a device that is not paired, the same way
    /// ``recordProtocolVersion(_:for:)`` does — the persistent stores have no
    /// row to write on, and a fake that accepted the write would let a test
    /// pass against a contract they cannot meet.
    func setLivePushChoice(_ choice: LivePushChoice, for deviceID: SyncDeviceID) {
        guard peers[deviceID] != nil else { return }
        livePushChoices[deviceID] = choice == .followsPlatformDefault ? nil : choice
    }

    var pinnedDeviceIDs: Set<SyncDeviceID> { Set(peers.keys) }
}
