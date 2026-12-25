import Foundation

/// The devices this one is paired with and what the user chose for each, as
/// read from the trust store once and kept in step with every write since.
struct Roster: Sendable {
    private(set) var peers: [SyncDeviceID: PairedPeer]
    private var choices: [SyncDeviceID: LivePushChoice]

    /// Reads everything or nothing, so a store that fails half way never leaves
    /// a peer known without the choice that may forbid pushing to it.
    init(reading trust: any TrustStore) async throws {
        var peers: [SyncDeviceID: PairedPeer] = [:]
        var choices: [SyncDeviceID: LivePushChoice] = [:]
        for peer in try await trust.pairedPeers() {
            peers[peer.deviceID] = peer
            choices[peer.deviceID] = try await trust.livePushChoice(for: peer.deviceID)
        }
        self.peers = peers
        self.choices = choices
    }

    mutating func add(_ peer: PairedPeer) {
        peers[peer.deviceID] = peer
    }

    mutating func remove(_ deviceID: SyncDeviceID) {
        peers[deviceID] = nil
        choices[deviceID] = nil
    }

    mutating func choose(_ choice: LivePushChoice, for deviceID: SyncDeviceID) {
        guard peers[deviceID] != nil else { return }
        choices[deviceID] = choice
    }

    /// Takes the name and platform a paired peer proved inside its tunnel, as
    /// ``PairedDeviceStoring/refreshPeerIdentity(_:)`` has already stored them.
    mutating func refresh(_ identity: PeerIdentity) {
        guard let held = peers[identity.deviceID] else { return }
        peers[identity.deviceID] = PairedPeer(
            certificateDER: held.certificateDER,
            deviceName: identity.deviceName,
            platform: identity.platform,
            pairedAt: held.pairedAt
        )
    }

    /// Live push for one device, seen from a device on `platform`.
    func livePush(for deviceID: SyncDeviceID, from platform: PeerPlatform) -> LivePushSetting {
        LivePushSetting(
            local: platform,
            remote: peers[deviceID]?.platform ?? .unknown,
            choice: choices[deviceID] ?? .followsPlatformDefault
        )
    }
}
