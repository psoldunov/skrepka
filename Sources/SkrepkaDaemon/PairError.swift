/// Why a request to pair named no device to dial, in words for whoever asked. A
/// dial that failed is a ``SkrepkaCore/PairingFailure``.
public enum PairError: Error, Sendable, CustomStringConvertible {
    case syncIsOff
    /// A blank selector, which would otherwise match every device in sight.
    case noDeviceNamed
    case notOnTheNetwork(String)

    public var description: String {
        switch self {
        case .syncIsOff:
            """
            sync is turned off on this device, so it cannot pair. Turn it on with \
            `skrepka config set sync.enabled on`, or restart skrepkad without --no-sync.
            """
        case .noDeviceNamed:
            Daemon.blankSelectorDetail
        case .notOnTheNetwork(let selector):
            """
            No single device on this network matches "\(selector)". \
            Run `skrepka peers` to see what is visible.
            """
        }
    }
}
