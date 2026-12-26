import Foundation
import SkrepkaIPC
import Testing

@testable import SkrepkaLinuxUI

@Suite("Settings: what the link owes the daemon")
struct PairingDebtsTests {
    typealias Fixture = SyncFixtures

    /// Its code no longer works, and the same device may since be pairing with
    /// `skrepka pair`.
    @Test("a dialled code is refused until it runs out, and not after")
    func dialledCodeRunsOut() {
        let proposal = Fixture.proposal(direction: PairingProposalDocument.Direction.outgoing)
        let debts = PairingDebts().settling(
            .finished(.pair(deviceID: Fixture.deckID), .proposed(proposal), refreshed: nil))

        #expect(debts.unanswered(at: proposal.expiresAt - 1) == [Fixture.deckID])
        #expect(debts.unanswered(at: proposal.expiresAt).isEmpty)
    }

    /// Verifies incoming proposals expire through either daemon notification path.
    /// - Parameter fromPeerList: Whether the proposal arrives in a peer-list refresh.
    @Test("an incoming code is refused only before expiry", arguments: [false, true])
    func incomingCodeRunsOut(fromPeerList: Bool) {
        let proposal = Fixture.proposal()
        let debts =
            fromPeerList
            ? PairingDebts().settling(.refreshed(Fixture.document(pairingRequests: [proposal])))
            : PairingDebts().hearing(proposal)

        #expect(debts.unanswered(at: proposal.expiresAt - 1) == [Fixture.deckID])
        #expect(debts.unanswered(at: proposal.expiresAt).isEmpty)
        #expect(debts.unanswered(at: proposal.expiresAt + 1).isEmpty)
    }
}
