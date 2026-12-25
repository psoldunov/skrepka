import Foundation
import SkrepkaCore
import SkrepkaLinuxPlatform
import SkrepkaRules
import SkrepkaSync

/// What `skrepka doctor` weighs, and the problems it amounts to.
struct DoctorFacts {
    /// What the session probe found, or nil before it has run.
    let session: SessionProbe.Report?
    /// Whether a clipboard backend is running. One the probe chose may have
    /// failed to start.
    let isBackendRunning: Bool
    let isShellExtensionLive: Bool
    let storageError: (any Error)?
    /// Nil while sync is not wanted, when nothing about it is a problem.
    let sync: SyncState?
    let wantedPorts: ListenerPorts
    let firewall: FirewallAdvice
    let clock: ClockCheck.Finding
    let now: Date

    /// Most serious first.
    var problems: [DiagnosticsProblem] {
        DiagnosticsProblem.ranked(
            storageProblems + captureProblems + (sync.map(syncProblems) ?? [])
                + (clock == .notSynchronised ? [.clockNotSet] : []))
    }

    private var storageProblems: [DiagnosticsProblem] {
        storageError.map { [.storageUnreadable(reason: String(describing: $0))] } ?? []
    }

    private var captureProblems: [DiagnosticsProblem] {
        guard !isShellExtensionLive else { return [] }
        if let problem = session?.problem?.asDiagnosticsProblem { return [problem] }
        guard isBackendRunning else { return [.clipboardNotWatched] }
        return session?.isXWaylandFallback == true ? [.waylandCopiesUnseen] : []
    }

    private func syncProblems(_ state: SyncState) -> [DiagnosticsProblem] {
        // One responder refusing fails browsing and publishing with the same
        // words, so only the first is said.
        let responder = state.problems.filter { $0.responderError != nil }.prefix(1)
        let others = state.problems.filter { $0.responderError == nil }
        let isExplained = state.problems.contains(where: \.keepsThisDeviceUnseen)
        return responder.map(DiagnosticsProblem.init)
            + (state.isPublished || isExplained ? [] : [.notVisible]) + others.map(Self.worded)
            + silentPeers(state) + Self.takenPorts(state, wanted: wantedPorts) + absentPeers(state)
    }

    /// A one-sided pairing with the command that clears it: a terminal has no
    /// button to dismiss it with.
    private static func worded(_ problem: SyncProblem) -> DiagnosticsProblem {
        guard case .oneSidedPairing(let deviceID, let name) = problem else {
            return DiagnosticsProblem(problem)
        }
        return .oneSidedPairing(name: name, clearedBy: "skrepka unpair \(deviceID.fingerprint)")
    }

    private func absentPeers(_ state: SyncState) -> [DiagnosticsProblem] {
        let absent = state.peers.filter { $0.paired != nil && $0.sighting == nil }
        return state.isPublished && !absent.isEmpty ? [.peersAbsent(PeerLabels.labels(for: absent))] : []
    }

    /// Peers this device reaches that have not connected back. See
    /// ``InboundSilence``.
    private func silentPeers(_ state: SyncState) -> [DiagnosticsProblem] {
        let silent = InboundSilence.silent(among: state.peers, now: now)
        guard !silent.isEmpty else { return [] }
        // The port the pairing listener asks for, as it is open only now and
        // then. `0` is a port the kernel picks anew, which no rule can name.
        let ports = Set([state.syncPort ?? wantedPorts.sync, wantedPorts.pairing]).filter { $0 != 0 }.sorted()
        let remedy = """
            Other devices need \(FirewallAdvice.describe(ports)) and UDP 5353. \
            \(firewall.remedy(opening: ports))
            """
        return [.peersSilent(PeerLabels.labels(for: silent), remedy: remedy)]
    }

    /// A listener that is not on the port it asked for, which a firewall rule
    /// written for that port no longer covers.
    static func takenPorts(_ state: SyncState, wanted ports: ListenerPorts) -> [DiagnosticsProblem] {
        [
            ("sync", ports.sync, state.syncPort),
            ("pairing", ports.pairing, state.window?.port),
        ].compactMap { use, wanted, bound in
            guard wanted != 0, let bound, bound != wanted else { return nil }
            return .portTaken(use: use, wanted: wanted, bound: bound)
        }
    }
}

extension SyncProblem {
    /// What the mDNS responder refused with, or nil for a problem elsewhere.
    var responderError: (any Error)? {
        switch self {
        case .discovery(let error), .publishing(let error, _): error
        case .listener, .roster, .oneSidedPairing, .pairingRefused: nil
        }
    }

    /// Whether it is reason enough for this device not to be published, so that
    /// no firewall need be suspected.
    var keepsThisDeviceUnseen: Bool {
        switch self {
        case .discovery, .publishing, .listener, .roster: true
        case .oneSidedPairing, .pairingRefused: false
        }
    }
}
