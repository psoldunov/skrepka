import SkrepkaRules
import SkrepkaSync

/// Why asking a device to pair came to nothing, in the sentence both platforms
/// show. The error itself goes to the log.
public struct PairingFailure: Error, Hashable, CustomStringConvertible {
    public let description: String

    /// - Parameters:
    ///   - error: what ``SyncSession/pair(_:)`` threw.
    ///   - name: what the user knows the device as.
    public init(_ error: any Error, pairingWith name: String, on platform: PeerPlatform) {
        description =
            switch error {
            case let error as SyncSessionError: Self.sentence(error, name: name, platform: platform)
            case PairingError.rejectedByPeer: "\(name) turned down the pairing."
            case PairingError.shortAuthenticationStringMismatch:
                """
                The two devices showed different codes, so pairing was stopped. \
                Try again, and if it happens twice do not pair on this network.
                """
            case PairingError.stalePairingTimestamp:
                "The pairing took too long to confirm. Start it again."
            case PairingError.selfPairing: "That is this device."
            default: "Could not pair with \(name). \(LinkFailure(error).sentence)"
            }
    }

    private static func sentence(
        _ error: SyncSessionError,
        name: String,
        platform: PeerPlatform
    ) -> String {
        switch error {
        case .notVisible, .unreachable(.notFound, _, _), .unreachable(.unreachable, _, _):
            "Could not reach \(name). Check that both devices are on the same network."
        case .notAcceptingPairing:
            """
            \(name) is not accepting new pairings. Allow new devices to pair there first — in \
            Skrepka's Sync settings, or with `skrepka pair` on Linux.
            """
        case .busy: "Another pairing is waiting for an answer. Finish that one first."
        case .timedOut:
            """
            \(name) did not answer the pairing in time. If it lists this device as paired now, \
            unpair it there, then start again.
            """
        case .unreachable(.noAnswer, let pairingPort, let syncPort) where platform == .linux:
            """
            \(name) did not answer. A firewall on it is the usual cause: allow incoming \
            \(FirewallAdvice.describe([syncPort, pairingPort].sorted())) and UDP 5353 there — on \
            NixOS, set programs.skrepka.openFirewall = true — then try again.
            """
        case .unreachable(.noAnswer, _, _):
            "\(name) did not answer. It may be asleep, or a firewall on it may be blocking Skrepka."
        case .unreachable(.refused, _, _):
            """
            \(name) turned the connection away. Its pairing window may have just closed — \
            allow pairing there again, then retry.
            """
        case .off, .proposalGone, .peerHasNotAnswered, .notRecorded:
            "The pairing with \(name) did not finish. Start it again."
        }
    }
}
