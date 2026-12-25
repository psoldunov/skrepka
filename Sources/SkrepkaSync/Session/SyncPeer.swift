import Foundation
import NIOCore
import NIOSSL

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
    /// Visible history changes applied from this peer, excluding tombstone maintenance.
    public var received = 0
    /// Whether the peer has reached this device's listener.
    public var hasDialledIn = false

    private var secureRefusals = 0
    private var countedFailure = false
    /// Three separate attempts failed securely without a completed exchange.
    public var pairingRefused: Bool { secureRefusals >= 3 }

    public init() {}

    /// Folds a link report into its counters.
    /// - Parameters:
    ///   - event: The link's latest report.
    ///   - now: The time of the report.
    mutating func note(_ event: LinkEvent, at now: Date) {
        let event = handshakeFailure(event)
        link = event
        switch event {
        case .connecting: countedFailure = false
        case .connected, .pushed: break
        case .synced(_, let changes):
            secureRefusals = 0
            received += changes
            lastSyncedAt = now
            firstSyncedAt = firstSyncedAt ?? now
        case .failed(let error):
            firstSyncedAt = nil
            if !countedFailure {
                secureRefusals = Self.isSecureRefusal(error) ? secureRefusals + 1 : 0
                countedFailure = true
            }
        }
    }

    /// Preserves a handshake refusal when its alert raced with the first write.
    /// - Parameter event: The connection report.
    /// - Returns: An incomplete handshake for a closed first write, otherwise the report.
    private func handshakeFailure(_ event: LinkEvent) -> LinkEvent {
        if case .connecting = link, case .failed(ChannelError.ioOnClosedChannel) = event {
            return .failed(SyncTLSError.handshakeIncomplete)
        }
        return event
    }

    /// Whether a secure handshake was refused rather than timing out or failing to resolve.
    /// - Parameter error: The connection failure.
    /// - Returns: Whether repeated failures warrant checking the pairing.
    private static func isSecureRefusal(_ error: any Error) -> Bool {
        switch error {
        case SyncTLSError.handshakeIncomplete, NIOSSLError.handshakeFailed, BoringSSLError.sslError: true
        default: false
        }
    }
}

/// What this device's own connection to a paired peer last did.
public enum LinkEvent: Sendable {
    /// Resolving and dialling.
    case connecting
    /// The tunnel is up, and the peer identified itself inside it.
    case connected(PeerIdentity)
    /// An index exchange finished. `learned` counts new items; `changes` counts visible history actions.
    case synced(learned: Int, changes: Int = 0)
    case pushed
    /// The connection ended or never started; the link tries again by itself.
    case failed(any Error)
}
