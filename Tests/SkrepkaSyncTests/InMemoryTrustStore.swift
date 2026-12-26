import Foundation

@testable import SkrepkaSync

/// A ``TrustStore`` that keeps everything in memory and forgets it on exit.
///
/// An actor, so the two connections of a loopback test can share one without a
/// lock.
actor InMemoryTrustStore: TrustStore {
    /// The write a store built with `failsOnSave` refuses with.
    enum Failure: Error {
        case cannotWrite
    }

    private var identity: DeviceCertificate?
    private var peers: [SyncDeviceID: PairedPeer] = [:]
    private var protocolMarks: [SyncDeviceID: ProtocolVersion] = [:]
    private var livePushChoices: [SyncDeviceID: LivePushChoice] = [:]

    private let failsOnSave: Bool
    /// How many pins were written.
    private(set) var saveCount = 0

    /// - Parameters:
    ///   - identity: An identity to start with. Passing one is what lets a test
    ///     use a fixture certificate instead of paying for key generation;
    ///     passing nil generates on first use, like a real store.
    ///   - failsOnSave: Whether every pin write throws.
    init(identity: DeviceCertificate? = nil, failsOnSave: Bool = false) {
        self.identity = identity
        self.failsOnSave = failsOnSave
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

    /// Writes a pin.
    ///
    /// - Parameter peer: The peer to pin.
    /// - Throws: ``Failure/cannotWrite`` when the store was built to fail.
    func savePairedPeer(_ peer: PairedPeer) throws {
        guard !failsOnSave else { throw Failure.cannotWrite }
        peers[peer.deviceID] = peer
        saveCount += 1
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

    /// Raises the version mark of a paired device, and does nothing for one that
    /// is not paired, the way the persistent stores do.
    ///
    /// - Parameters:
    ///   - version: The version the device offered.
    ///   - deviceID: The device that offered it.
    func recordProtocolVersion(_ version: ProtocolVersion, for deviceID: SyncDeviceID) {
        guard peers[deviceID] != nil else { return }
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
