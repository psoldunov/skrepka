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
    /// Unanswered proposals this link owns, including each code's expiry.
    /// Incoming proposals are replaced by each complete peer-list refresh.
    private var proposals: [String: PairingProposalDocument] = [:]

    /// The devices to refuse: those still waiting at `now` for this window's
    /// answer. One whose proposal was answered or has expired is left out,
    /// because the same device may since be pairing with `skrepka pair`, which
    /// this window must not refuse.
    /// - Parameter now: The time at which the link closes.
    /// - Returns: The sorted device IDs whose proposals are still answerable.
    func unanswered(at now: Date) -> [String] {
        proposals.filter { $0.value.expiresAt > now }.keys.sorted()
    }

    /// These debts with what `event` settled or added.
    /// - Parameter event: The daemon event that changes ownership or proposals.
    /// - Returns: The updated debts.
    func settling(_ event: SyncEvent) -> PairingDebts {
        var next = self
        switch event {
        case .finished(.openPairingWindow, .opened, _):
            next.ownsPairingWindow = true
        case .finished(.closePairingWindow, .answered(let document), _) where document.ok:
            next.ownsPairingWindow = false
        case .finished(.pair, .proposed(let proposal), _):
            next.proposals[proposal.deviceID] = proposal
        case .finished(.answer(let deviceID, _), _, _):
            next.proposals[deviceID] = nil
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
    /// - Parameter proposal: The proposal received through the daemon signal.
    /// - Returns: The debts including the incoming proposal, or these debts for an outgoing one.
    func hearing(_ proposal: PairingProposalDocument) -> PairingDebts {
        guard proposal.direction == PairingProposalDocument.Direction.incoming else { return self }
        var next = self
        next.proposals[proposal.deviceID] = proposal
        return next
    }

    /// These debts with the daemon's own account of the pairing window and of
    /// who is still waiting.
    /// - Parameter document: The latest peer list, with incoming proposals when supported.
    /// - Returns: The debts reconciled with the peer list.
    private func heeding(_ document: PeersDocument) -> PairingDebts {
        var next = self
        if document.pairingPort == nil { next.ownsPairingWindow = false }
        if let requests = document.pairingRequests {
            next.proposals = next.proposals.filter {
                $0.value.direction != PairingProposalDocument.Direction.incoming
            }
            for proposal in requests { next.proposals[proposal.deviceID] = proposal }
        }
        return next
    }
}
