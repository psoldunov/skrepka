import Foundation

/// Everything a ``SyncSession`` can tell its caller, at one instant.
public struct SyncState: Sendable {
    /// This device's identity, or nil while sync is off.
    public let deviceID: SyncDeviceID?
    /// The pinned listener's port, as bound.
    public let syncPort: Int?
    public let isPublished: Bool
    public let window: PairingWindow?
    /// Every paired device, and every other device in sight. Unordered by
    /// design: each surface sorts by the name it shows.
    public let peers: [SyncPeer]
    /// Pairings with a code to show, oldest first.
    public let proposals: [SyncProposal]
    public let problems: [SyncProblem]

    public var isOn: Bool { deviceID != nil }
}

/// The span in which a device that has never paired with this one may connect.
public struct PairingWindow: Sendable, Hashable {
    public let port: Int
    public let closesAt: Date
}

/// A pairing in progress, from the moment both screens can show its code.
public struct SyncProposal: Sendable, Hashable, Identifiable {
    public enum Direction: Sendable {
        case incoming, outgoing
    }

    public enum Stage: Sendable {
        /// The other device's user has not decided. Outgoing only.
        case waitingForPeer
        /// This device's user has to compare the code and answer.
        case awaitingAnswer
    }

    public let id: UUID
    public let deviceID: SyncDeviceID
    /// What the peer calls itself: a label it chose, not an identity.
    public let name: String
    public let platform: PeerPlatform
    /// The code the two users compare, rendered for display.
    public let code: String
    public let direction: Direction
    public internal(set) var stage: Stage
    /// When the proposal refuses itself, if it does.
    public internal(set) var expiresAt: Date?
}

/// Something wrong that outlasts the call it came from.
public enum SyncProblem: Sendable {
    /// Peers cannot be found: no responder, no network, or no permission.
    case discovery(any Error)
    /// This device is not published. `willRetry` is false once retrying has
    /// stopped, until the network next comes back.
    case publishing(any Error, willRetry: Bool)
    case listener(any Error)
    /// The paired devices could not be read, so none is served.
    case roster(any Error)
    /// The other device may list this one as paired although this one does not
    /// list it, and not because its user refused. The other device cannot say
    /// so, so it stands until the two pair or ``SyncSession/unpair(_:)`` drops
    /// it.
    case oneSidedPairing(SyncDeviceID, name: String)
    case pairingRefused(SyncDeviceID, name: String)
}
