import Foundation
import SkrepkaSync

/// Turns a sync failure into a sentence for the user.
///
/// Only what a user can act on is told apart. The error itself goes to the log.
enum SyncFailureText {
    /// The one failure with a switch behind it, so it is worded as an
    /// instruction and shown next to a button that opens System Settings.
    static let localNetworkDenied = """
        Skrepka needs access to your local network to find the devices you pair \
        with. Allow it in System Settings ▸ Privacy & Security ▸ Local Network.
        """

    // MARK: - What still stands

    static func describe(_ problem: SyncProblem) -> String {
        switch problem {
        case .discovery(DiscoveryError.localNetworkDenied),
            .publishing(DiscoveryError.localNetworkDenied, willRetry: _):
            localNetworkDenied
        case .discovery:
            "Skrepka cannot see the local network yet."
        case .publishing(_, willRetry: true):
            "Skrepka could not publish this Mac on the local network. It will try again by itself."
        case .publishing:
            """
            Skrepka could not publish this Mac on the local network, so other \
            devices will not see it here. Turn sharing off and on again to retry.
            """
        case .listener(let error):
            couldNotListen(error)
        case .roster:
            "Skrepka could not read the devices you have paired with, so none of them can sync."
        case .oneSidedPairing(_, let name):
            """
            \(name) may list this Mac as paired, but this Mac did not save the \
            pairing. Pair again, or unpair this Mac there.
            """
        }
    }

    // MARK: - What was asked for and did not happen

    static func couldNotStart(_ error: any Error) -> String {
        guard error is KeychainTrustStoreError else { return couldNotListen(error) }
        return """
            Skrepka could not read this Mac's identity from your keychain, so \
            sharing is not running. Turn it off and on again to retry.
            """
    }

    static func couldNotListen(_: any Error) -> String {
        "Skrepka could not open a port for other devices to connect to."
    }

    static func couldNotForget(_: any Error) -> String { "Skrepka could not forget that device." }

    static func couldNotSave(_: any Error) -> String { "Skrepka could not save that setting." }

    static func couldNotAccept(_ error: any Error, from name: String) -> String {
        if case SyncSessionError.proposalGone = error { return withdrawn(by: name) }
        return "Skrepka could not save the pairing with \(name). Pair again."
    }

    static func withdrawn(by name: String) -> String {
        "The pairing with \(name) ended before you answered. Start it again."
    }

    /// Why asking `peer` to pair came to nothing.
    static func describe(_ error: any Error, pairingWith peer: SyncPeer) -> String {
        guard let error = error as? SyncSessionError else { return describe(error) }
        return switch error {
        case .notVisible: "Could not find \(peer.name) on the network."
        case .notAcceptingPairing: "\(peer.name) is not accepting new pairings right now."
        case .busy: "Another pairing is waiting for your answer. Finish that one first."
        case .timedOut: "\(peer.name) did not answer the pairing in time. Start it again."
        case .unreachable(let failure, let pairingPort, let syncPort):
            describe(failure, dialling: peer, ports: ports(sync: syncPort, pairing: pairingPort))
        case .off, .proposalGone, .peerHasNotAnswered, .notRecorded:
            "The pairing with \(peer.name) did not finish. Start it again."
        }
    }

    /// A dial to pair that never reached the device.
    ///
    /// A Linux machine that does not answer gets the ports to open, because a
    /// firewall is nearly always why: NixOS ships its firewall on and dropping.
    private static func describe(
        _ failure: DialFailure,
        dialling peer: SyncPeer,
        ports: String
    ) -> String {
        switch failure {
        case .noAnswer where peer.platform == .linux:
            """
            \(peer.name) did not answer. A firewall on it is the usual cause: allow incoming \
            TCP \(ports) and UDP 5353 there — on NixOS, set \
            programs.skrepka.openFirewall = true — then try again.
            """
        case .noAnswer:
            "\(peer.name) did not answer. It may be asleep, or a firewall on it may be blocking Skrepka."
        case .refused:
            """
            \(peer.name) turned the connection away. Its pairing window may have just closed — \
            allow pairing there again, then retry.
            """
        case .unreachable:
            "\(peer.name) cannot be reached from this Mac's network."
        case .notFound:
            "Could not find \(peer.name) on the network."
        }
    }

    /// "ports 27182–27183", or both ports by name when they are not a range.
    private static func ports(sync: Int, pairing: Int) -> String {
        pairing == sync + 1 ? "ports \(sync)–\(pairing)" : "ports \(sync) and \(pairing)"
    }

    // MARK: - A connection

    /// Why the connection to a device failed, said under or beside its name.
    static func describe(_ error: any Error) -> String {
        switch error {
        case let error as SyncTLSError: describe(error)
        case let error as PairingError: describe(error)
        case let error as DiscoveryError: describe(error)
        default: DialFailure(error).map { describe($0) } ?? "Could not connect."
        }
    }

    private static func describe(_ failure: DialFailure) -> String {
        switch failure {
        case .noAnswer: "Not answering. It may be asleep, or a firewall on it may be blocking Skrepka."
        case .refused: "Turned the connection away. Skrepka may not be running there."
        case .unreachable: "Not reachable from this Mac's network."
        case .notFound: "Could not find this device on the network."
        }
    }

    private static func describe(_ error: DiscoveryError) -> String {
        switch error {
        case .localNetworkDenied: localNetworkDenied
        default: "Could not find this device on the network."
        }
    }

    private static func describe(_ error: SyncTLSError) -> String {
        switch error {
        case .unpinnedCertificate:
            """
            This device presented a different identity than the one you paired \
            with. Unpair and pair again if Skrepka was reinstalled on it.
            """
        case .handshakeTimedOut, .handshakeIncomplete:
            "The secure connection did not complete."
        case .verificationDisabled, .minimumVersionTooLow, .emptyCertificateChain,
            .peerCertificateUnreadable:
            "The secure connection was refused."
        }
    }

    private static func describe(_ error: PairingError) -> String {
        switch error {
        case .reachedTheWrongPeer, .identityChangedInsideTunnel,
            .certificateDoesNotMatchTunnel, .certificateDoesNotMatchClaim:
            """
            The connection reached a different device than the one it was for. \
            Nothing was synced.
            """
        case .protocolDowngrade, .protocolVersionChangedInsideTunnel:
            """
            This device is offering an older protocol than it used before, so \
            Skrepka refused it.
            """
        case .rejectedByPeer:
            "The other device turned down the pairing."
        case .shortAuthenticationStringMismatch:
            """
            The two devices showed different codes, so pairing was stopped. \
            Try again, and if it happens twice do not pair on this network.
            """
        case .stalePairingTimestamp:
            "The pairing took too long to confirm. Start it again."
        case .selfPairing:
            "That is this device."
        }
    }
}
