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
}
