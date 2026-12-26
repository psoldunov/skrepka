import Foundation

@testable import SkrepkaSync

/// Session states as a test writes them down, for what the daemon makes of
/// them.
enum SyncFixtures {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func paired(
        _ seed: String,
        named name: String,
        platform: PeerPlatform = .macos
    ) -> PairedPeer {
        PairedPeer(
            certificateDER: Data(seed.utf8), deviceName: name, platform: platform, pairedAt: now)
    }

    static func sighting(
        of deviceID: SyncDeviceID,
        named name: String,
        pairingPort: UInt16? = nil
    ) -> PeerSighting {
        PeerSighting(
            peer: DiscoveredPeer(
                instanceName: name,
                serviceType: ServiceDescriptor.serviceType,
                domain: "local.",
                interfaceIndex: nil,
                advertisement: .unread
            ),
            advertisement: PeerAdvertisement(
                deviceID: deviceID,
                displayName: name,
                platform: .macos,
                protocolVersion: .current,
                pairingPort: pairingPort
            )
        )
    }

    /// A paired peer, in sight unless told otherwise.
    static func peer(
        _ paired: PairedPeer,
        isSighted: Bool = true,
        choice: LivePushChoice = .followsPlatformDefault,
        activity: PeerActivity = PeerActivity()
    ) -> SyncPeer {
        SyncPeer(
            id: paired.deviceID,
            paired: paired,
            sighting: isSighted ? sighting(of: paired.deviceID, named: paired.deviceName) : nil,
            livePush: LivePushSetting(local: .linux, remote: paired.platform, choice: choice),
            activity: activity
        )
    }

    /// A device in sight that is not paired.
    static func stranger(_ seed: String, named name: String, pairingPort: UInt16? = nil) -> SyncPeer {
        let deviceID = SyncDeviceID(certificateDER: Data(seed.utf8))
        return SyncPeer(
            id: deviceID,
            paired: nil,
            sighting: sighting(of: deviceID, named: name, pairingPort: pairingPort),
            livePush: LivePushSetting(local: .linux, remote: .macos)
        )
    }

    static func proposal(
        from seed: String,
        named name: String? = nil,
        _ direction: SyncProposal.Direction = .incoming,
        stage: SyncProposal.Stage = .awaitingAnswer
    ) -> SyncProposal {
        let deviceID = SyncDeviceID(certificateDER: Data(seed.utf8))
        return SyncProposal(
            id: UUID(),
            deviceID: deviceID,
            name: name ?? deviceID.fingerprint,
            platform: .macos,
            code: "A3F2-91BC",
            direction: direction,
            stage: stage,
            expiresAt: now
        )
    }

    /// Sync on, published, and nothing wrong unless a test says so.
    static func state(
        syncPort: Int? = 27182,
        isPublished: Bool = true,
        window: PairingWindow? = nil,
        peers: [SyncPeer] = [],
        proposals: [SyncProposal] = [],
        problems: [SyncProblem] = []
    ) -> SyncState {
        SyncState(
            deviceID: SyncDeviceID(certificateDER: Data("this device".utf8)),
            syncPort: syncPort,
            isPublished: isPublished,
            window: window,
            peers: peers,
            proposals: proposals,
            problems: problems
        )
    }
}
