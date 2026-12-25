import Foundation

/// One other device: paired, in sight, or both.
public struct SyncPeer: Sendable, Identifiable {
    public let id: SyncDeviceID
    /// The pairing record, or nil for a device that is only in sight.
    public let paired: PairedPeer?
    public let sighting: PeerSighting?
    public let livePush: LivePushSetting
    public let activity: PeerActivity

    public init(
        id: SyncDeviceID,
        paired: PairedPeer?,
        sighting: PeerSighting?,
        livePush: LivePushSetting,
        activity: PeerActivity = PeerActivity()
    ) {
        self.id = id
        self.paired = paired
        self.sighting = sighting
        self.livePush = livePush
        self.activity = activity
    }

    /// The name proved inside the tunnel, then the advertised one, then the
    /// fingerprint — in the order of how much each is worth.
    ///
    /// A device this one dialled to pair is recorded under its fingerprint until
    /// its first `hello`, which is no name at all.
    public var name: String {
        if let name = paired?.deviceName, !name.isEmpty, name != id.fingerprint { return name }
        return sighting?.name ?? id.fingerprint
    }

    public var platform: PeerPlatform {
        if let platform = paired?.platform, platform != .unknown { return platform }
        return sighting?.advertisement.platform ?? .unknown
    }
}

extension [SyncPeer] {
    /// Paired devices, then the rest, each by name. Two devices of one name
    /// keep their places whatever order they were reported in.
    public var pairedFirst: [SyncPeer] {
        sorted { first, second in
            guard (first.paired == nil) == (second.paired == nil) else { return first.paired != nil }
            let order = first.name.localizedCaseInsensitiveCompare(second.name)
            return order == .orderedSame ? first.id < second.id : order == .orderedAscending
        }
    }
}

/// A device seen on the network, with its record read.
public struct PeerSighting: Sendable, Hashable {
    public let peer: DiscoveredPeer
    public let advertisement: PeerAdvertisement

    public init(peer: DiscoveredPeer, advertisement: PeerAdvertisement) {
        self.peer = peer
        self.advertisement = advertisement
    }

    public var name: String {
        guard let name = advertisement.displayName, !name.isEmpty else { return peer.instanceName }
        return name
    }
}

/// What has passed between this device and one peer since sync came on.
public struct PeerActivity: Sendable {
    /// The last thing this device's own connection to the peer reported.
    public var link: LinkEvent?
    public var lastSyncedAt: Date?
    /// The first exchange since the link last failed.
    public var firstSyncedAt: Date?
    /// Items the peer gave this device, by exchange or live push.
    public var received = 0
    /// Live pushes written to the peer.
    public var pushed = 0
    /// Whether the peer has reached this device's listener.
    public var hasDialledIn = false

    public init() {}

    /// Folds one link report into the counts it moves.
    mutating func note(_ event: LinkEvent, at now: Date) {
        link = event
        switch event {
        case .connecting, .connected: break
        case .synced(let learned):
            received += learned
            lastSyncedAt = now
            firstSyncedAt = firstSyncedAt ?? now
        case .pushed: pushed += 1
        case .failed: firstSyncedAt = nil
        }
    }
}

/// What this device's own connection to a paired peer last did.
public enum LinkEvent: Sendable {
    /// Resolving and dialling.
    case connecting
    /// The tunnel is up, and the peer identified itself inside it.
    case connected(PeerIdentity)
    /// An index exchange finished. `learned` counts items new to this device.
    case synced(learned: Int)
    case pushed
    /// The connection ended or never started; the link tries again by itself.
    case failed(any Error)
}
