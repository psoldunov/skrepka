/// Why this device's own connection to another one failed, told apart only as
/// far as a user can act on.
public enum LinkFailure: String, Sendable, Hashable, CaseIterable {
    /// Nothing came back: asleep, or a firewall that drops packets.
    case noAnswer
    /// The machine is there and nothing listens on that port.
    case refused
    /// No route from here.
    case unreachable
    /// Its address did not resolve.
    case notFound
    /// Its certificate is not the one that was paired.
    case identityChanged
    /// A different device answered.
    case wrongDevice
    /// It offers an older protocol than it has spoken before.
    case olderProtocol
    /// TLS did not complete, as when the other device has dropped the pairing.
    case insecure
    case localNetworkDenied
    case other

    public var sentence: String {
        switch self {
        case .noAnswer:
            "Not answering. It may be asleep, or a firewall on it may be blocking Skrepka."
        case .refused:
            "Turned the connection away. Check that Skrepka is running there."
        case .unreachable:
            "Cannot be reached from here. Check that both devices are on the same network."
        case .notFound:
            "Could not be found. Check that both devices are on the same network."
        case .identityChanged:
            """
            Presented a different identity than the one you paired with. Unpair and \
            pair again if Skrepka was reinstalled on it.
            """
        case .wrongDevice:
            "The connection reached a different device than the one it was for. Nothing was synced."
        case .olderProtocol:
            "Offered an older protocol than it used before, so Skrepka refused it."
        case .insecure:
            "The secure connection did not complete. If this device was unpaired there, pair them again."
        case .localNetworkDenied:
            "Skrepka is not allowed to use the local network on this device."
        case .other:
            "Could not connect. Skrepka tries again by itself."
        }
    }
}
