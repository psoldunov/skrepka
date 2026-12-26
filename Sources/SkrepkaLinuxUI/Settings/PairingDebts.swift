import Foundation
import SkrepkaIPC

/// Pairing proposals and the pairing window this Settings link still owes an answer.
struct PairingDebts: Sendable {
    /// Whether the link owns an unclosed pairing window.
    private(set) var ownsPairingWindow = false
    /// Unanswered proposals this link owns, including each code's expiry.
    /// Incoming proposals are replaced by each complete peer-list refresh.
    private var proposals: [String: PairingProposalDocument] = [:]

    /// Lists answerable proposals, leaving expired ones out to protect later CLI pairings.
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

    /// Takes ownership of incoming proposals; outgoing signals belong to the dialing client.
    /// - Parameter proposal: The proposal received through the daemon signal.
    /// - Returns: The debts including the incoming proposal, or these debts for an outgoing one.
    func hearing(_ proposal: PairingProposalDocument) -> PairingDebts {
        guard proposal.direction == PairingProposalDocument.Direction.incoming else { return self }
        var next = self
        next.proposals[proposal.deviceID] = proposal
        return next
    }

    /// Reconciles ownership with the daemon's complete peer list.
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
