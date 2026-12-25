import Foundation
import SkrepkaIPC

/// What a ``DaemonLink`` has to undo when its window goes away: the pairing
/// window it opened, and the proposals nobody has answered through it. The link
/// sees every proposal and every answer, which is why this is kept from what it
/// hears rather than read off the prompt.
struct PairingDebts: Sendable {
    /// Whether the pairing window is one this link opened and nobody has
    /// closed since. A window that expired, or that somebody else closed, is no
    /// longer its own.
    private(set) var ownsPairingWindow = false
    /// Devices this link dialled whose code nobody has answered through it, and
    /// when each code runs out.
    private var dialled: [String: Date] = [:]
    /// Peers that dialled in and still wait, as last heard: the signal adds one,
    /// and each read of the peer list replaces them all.
    private var dialledIn: Set<String> = []

    /// The devices to refuse: those still waiting at `now` for this window's
    /// answer. One whose proposal was answered or has expired is left out,
    /// because the same device may since be pairing with `skrepka pair`, which
    /// this window must not refuse.
    func unanswered(at now: Date) -> [String] {
        dialledIn.union(dialled.filter { $0.value > now }.keys).sorted()
    }

    /// These debts with what `event` settled or added.
    func settling(_ event: SyncEvent) -> PairingDebts {
        var next = self
        switch event {
        case .finished(.openPairingWindow, .opened, _):
            next.ownsPairingWindow = true
        case .finished(.closePairingWindow, .answered(let document), _) where document.ok:
            next.ownsPairingWindow = false
        case .finished(.pair, .proposed(let proposal), _):
            next.dialled[proposal.deviceID] = proposal.expiresAt
        case .finished(.answer(let deviceID, _), _, _):
            next.dialled[deviceID] = nil
            next.dialledIn.remove(deviceID)
        default:
            break
        }
        switch event {
        case .refreshed(let document), .finished(_, _, refreshed: .some(let document)):
            return next.heeding(document)
        default:
            return next
        }
    }

    /// These debts with a proposal the signal told of, if a peer made it. An
    /// outgoing one is another client's dial — `skrepka pair --peer` — and not
    /// this link's to refuse.
    func hearing(_ proposal: PairingProposalDocument) -> PairingDebts {
        guard proposal.direction == PairingProposalDocument.Direction.incoming else { return self }
        var next = self
        next.dialledIn.insert(proposal.deviceID)
        return next
    }

    /// These debts with the daemon's own account of the pairing window and of
    /// who is still waiting.
    private func heeding(_ document: PeersDocument) -> PairingDebts {
        var next = self
        if document.pairingPort == nil { next.ownsPairingWindow = false }
        if let requests = document.pairingRequests { next.dialledIn = Set(requests.map(\.deviceID)) }
        return next
    }
}
