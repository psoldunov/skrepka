import Foundation
import SkrepkaIPC
import SkrepkaLinuxPlatform
import SkrepkaSync

/// What `skrepka doctor` says is wrong between this machine and the others.
extension Daemon {
    /// Who answers for this device on the network, and what is wrong with that.
    func responder(_ state: SyncState) async -> (name: String, problem: String?) {
        guard !isSyncLockedOff else { return ("off", "sync is turned off with --no-sync") }
        guard settings.sync.enabled else { return ("off", "sync is turned off in the settings") }
        guard state.isOn else { return ("none", "sync is not running") }
        let problem = Self.discoveryProblem(state.problems)
        guard let discovery else { return (problem == nil ? "avahi" : "none", problem) }
        return (await discovery.isSelfPublishing ? Self.selfPublishingLabel : "avahi", problem)
    }

    /// Named as the responder rather than as a problem: the device is
    /// published, and peers can find it.
    static let selfPublishingLabel =
        "avahi for browsing, skrepkad for publishing (avahi's publishing is disabled on this system)"

    private static func discoveryProblem(_ problems: [SyncProblem]) -> String? {
        for problem in problems {
            switch problem {
            case .discovery(let error), .publishing(let error, _): return String(describing: error)
            case .listener, .roster, .oneSidedPairing: continue
            }
        }
        return nil
    }

    /// Everything wrong with sync, in sentences.
    ///
    /// - Parameter responderProblem: ``responder(_:)``'s, or nil.
    func syncProblems(_ state: SyncState, responderProblem: String?) -> [String] {
        guard isSyncWanted else { return [] }
        var found: [String] = []
        if let responderProblem {
            found.append("Peer discovery or publishing is not working: \(responderProblem)")
        } else if !state.isPublished {
            found.append(
                """
                This device is not published on the local network, so no peer can find it. \
                A firewall is the usual cause — Fedora ships firewalld active, which blocks \
                mDNS by default.
                """
            )
        }
        return found + state.problems.compactMap(Self.sentence)
            + Self.absentPeerProblems(state)
            + Self.silentPeerProblems(state, now: Date(), wanted: listenerPorts)
            + Self.listenerPortProblems(state, wanted: listenerPorts)
    }

    /// A problem ``responder(_:)`` does not already report, as a sentence.
    private static func sentence(_ problem: SyncProblem) -> String? {
        switch problem {
        case .discovery, .publishing:
            nil
        case .listener(let error):
            "Skrepka cannot listen for other devices: \(error)"
        case .roster(let error):
            "The paired devices could not be read, so nothing syncs: \(error)"
        case .oneSidedPairing(let deviceID, let name):
            """
            Pairing with \(SafeText.oneLine(name, limit: SafeText.nameLimit)) \
            (\(deviceID.fingerprint)) did not finish. \(PairError.oneSidedWarning)
            """
        }
    }

    private static func absentPeerProblems(_ state: SyncState) -> [String] {
        let absent = state.peers.filter { $0.paired != nil && $0.sighting == nil }
        guard state.isPublished, !absent.isEmpty else { return [] }
        return [
            """
            Paired but not on the network right now: \
            \(PeerLabels.labels(for: absent).joined(separator: ", ")). \
            Either the peer is asleep, or the two machines are on different networks.
            """
        ]
    }

    /// One line naming every paired peer that this device reaches and that has
    /// not connected back, with how to open this machine's firewall. See
    /// ``InboundSilence``.
    private static func silentPeerProblems(
        _ state: SyncState,
        now: Date,
        wanted: ListenerPorts
    ) -> [String] {
        let silent = InboundSilence.silent(among: state.peers, now: now)
        guard !silent.isEmpty else { return [] }
        // The port the pairing listener asks for, as it is open only now and
        // then. `0` is a port the kernel picks anew, which no rule can name.
        let ports = Set([state.syncPort ?? wanted.sync, wanted.pairing]).filter { $0 != 0 }.sorted()
        return [
            """
            Paired devices this one reaches have not connected back: \
            \(PeerLabels.labels(for: silent).joined(separator: ", ")). Nothing copied \
            on them reaches this clipboard, and their history arrives only when this device \
            asks for it. A firewall here is the usual cause — other devices need \
            \(FirewallAdvice.describe(ports)) and UDP 5353. \
            \(FirewallAdvice.current().remedy(opening: ports))
            """
        ]
    }

    /// One line per listener that is not on the port it asked for, because a
    /// firewall rule written for that port no longer covers it.
    static func listenerPortProblems(_ state: SyncState, wanted: ListenerPorts) -> [String] {
        [
            (name: "sync", wanted: wanted.sync, bound: state.syncPort),
            (name: "pairing", wanted: wanted.pairing, bound: state.window?.port),
        ].compactMap { listener in
            let port = listener.wanted
            guard port != 0, let bound = listener.bound, bound != port else { return nil }
            return """
                Another program holds TCP port \(port), so Skrepka listens for \(listener.name) on \
                \(bound) instead — a firewall rule written for port \(port) does not cover it. \
                Stop whatever holds \(port) (`ss -ltnp 'sport = :\(port)'` names it), then \
                restart skrepkad.
                """
        }
    }
}
