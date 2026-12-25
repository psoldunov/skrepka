import Foundation

/// What the two platforms ask of one ``SyncSession`` differently.
public struct SyncPolicy: Sendable {
    /// How many pairing proposals may wait for this device's user at once.
    public enum Prompts: Sendable {
        /// One, whoever it is from: stacked approval sheets are how a user is
        /// worn into confirming one without reading it.
        case oneAtATime
        case onePerPeer
    }

    public var platform: PeerPlatform
    public var ports: ListenerPorts
    public var prompts: Prompts

    /// How long a proposal waits for this device's user before it is refused,
    /// or nil to wait as long as the user takes. An incoming one never outlives
    /// its pairing window either way.
    public var answerLimit: Duration?

    /// How long ``SyncSession/pair(_:)`` may take in all: resolving, dialling
    /// and the other device's user deciding.
    public var pairingLimit: Duration

    /// Every interface, because a peer on the LAN is the point.
    var listenHost = "0.0.0.0"

    /// A sheet in front of a user who can cancel it.
    public static let mac = SyncPolicy(
        platform: .macos, ports: .any, prompts: .oneAtATime, answerLimit: nil, pairingLimit: .seconds(150))

    /// A daemon that may have no client attached, on a bus that answers one
    /// call at a time.
    public static func linux(ports: ListenerPorts) -> SyncPolicy {
        SyncPolicy(
            platform: .linux,
            ports: ports,
            prompts: .onePerPeer,
            answerLimit: .seconds(120),
            pairingLimit: .seconds(30)
        )
    }
}
