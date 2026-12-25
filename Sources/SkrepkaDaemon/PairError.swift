import SkrepkaSync

/// Why a pairing could not be started, in words for whoever asked. Each device
/// is named the way the caller named it.
public enum PairError: Error, Sendable, CustomStringConvertible {
    case syncIsOff
    /// A blank selector, which would otherwise match every device in sight.
    case noDeviceNamed
    case notOnTheNetwork(String)
    case notAcceptingPairing(String)
    case alreadyWaiting(String)
    /// This device's user turned it down before the other one had answered.
    case withdrawn(String)
    case tookTooLong(String)
    /// Nothing was exchanged, so nothing one-sided can have been recorded.
    case couldNotReach(String, DialFailure, port: Int)

    /// What ``SkrepkaSync/SyncSession/pair(_:)`` threw, or nil for an error it
    /// does not throw.
    init?(_ error: SyncSessionError, peer: String) {
        switch error {
        case .off: self = .syncIsOff
        case .notVisible: self = .notOnTheNetwork(peer)
        case .notAcceptingPairing: self = .notAcceptingPairing(peer)
        case .busy: self = .alreadyWaiting(peer)
        case .proposalGone: self = .withdrawn(peer)
        case .timedOut: self = .tookTooLong(peer)
        case .unreachable(let failure, let port, _): self = .couldNotReach(peer, failure, port: port)
        case .peerHasNotAnswered, .notRecorded: return nil
        }
    }

    public var description: String {
        switch self {
        case .syncIsOff:
            """
            sync is turned off on this device, so it cannot pair. Turn it on with \
            `skrepka config set sync.enabled on`, or restart skrepkad without --no-sync.
            """
        case .noDeviceNamed:
            Daemon.blankSelectorDetail
        case .couldNotReach(let peer, let failure, let port):
            failure.pairingSentence(peer: peer, port: port)
        case .alreadyWaiting(let peer):
            "A pairing with \"\(peer)\" is already waiting for an answer. Answer it first."
        case .withdrawn(let peer):
            "The pairing with \"\(peer)\" was called off before it finished."
        case .tookTooLong(let peer):
            """
            "\(peer)" did not finish pairing in time. \
            \(PairError.oneSidedWarning) \
            Then check that both are on the same network and that a pairing \
            window is still open on that one.
            """
        case .notOnTheNetwork(let peer):
            """
            No single device on this network matches "\(peer)". \
            Run `skrepka peers` to see what is visible.
            """
        case .notAcceptingPairing(let peer):
            """
            "\(peer)" is not accepting new pairings. \
            Open a pairing window on that device first — `skrepka pair` on Linux, or \
            the Sync pane in Settings on a Mac.
            """
        }
    }

    /// Said whenever a pairing ends after the *far* side may already have
    /// recorded this device, which it does the moment its own user accepts.
    static let oneSidedWarning = """
        That device may now list this one as paired even though this one does not — \
        forget it there (`skrepka unpair` on Linux, or the Sync pane in Settings on a \
        Mac) before trying again, or the two will disagree about whether they are paired.
        """
}
