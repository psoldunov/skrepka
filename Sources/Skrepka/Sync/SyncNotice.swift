import SkrepkaCore
import SkrepkaSync

/// One warning on the Sync pane, and the button that settles it, if any does.
struct SyncNotice: Hashable {
    enum Remedy: Hashable {
        /// Only a refused permission sends the user to System Settings. A Mac
        /// whose Wi-Fi is off has nothing to change there.
        case allowLocalNetwork
        /// For a warning about another device that this Mac cannot tell has
        /// been dealt with.
        case dismiss(SyncDeviceID)
    }

    let message: String
    let remedy: Remedy?
}

extension SyncNotice {
    /// Describes a session problem with its available UI remedy.
    /// - Parameter problem: The session problem.
    init(_ problem: SyncProblem) {
        let standing = DiagnosticsProblem(problem)
        message = "\(standing.summary) \(standing.remedy)"
        remedy =
            switch problem {
            case .discovery(DiscoveryError.localNetworkDenied),
                .publishing(DiscoveryError.localNetworkDenied, willRetry: _):
                .allowLocalNetwork
            case .oneSidedPairing(let deviceID, _): .dismiss(deviceID)
            case .discovery, .publishing, .listener, .roster, .pairingRefused: nil
            }
    }
}
