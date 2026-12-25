import SkrepkaIPC
import Testing

@testable import SkrepkaLinuxUI

/// The requests to pair behind the one on screen, which only the daemon knows
/// to be still alive.
@Suite("Settings: requests to pair that wait their turn")
struct SyncModelWaitingTests {
    typealias Fixture = SyncFixtures

    /// The session closes its window on the first pairing that succeeds, and
    /// refuses whoever else came through it.
    @Test("a device the daemon refused while it waited is never asked about")
    func refusedWhileWaiting() {
        let requests = [Fixture.proposal(), Fixture.proposal(Fixture.laptopID, name: "Laptop")]
        let two = requests.reduce(Fixture.model(Fixture.document(pairingPort: 5555))) {
            $0.applying(.pairingRequested($1), now: Fixture.now).model
        }
        let done = two.sending(.answer(deviceID: Fixture.deckID, accept: true)).applying(
            .finished(
                .answer(deviceID: Fixture.deckID, accept: true),
                .answered(.succeeded("paired", subject: Fixture.deckID)),
                refreshed: Fixture.document(pairingRequests: [])),
            now: Fixture.now
        ).model
        #expect(done.prompt == nil)
        #expect(done.waiting.isEmpty)
        #expect(done.notice?.message == "Paired with Deck.")
    }

    /// A list read before a request came in can arrive after it.
    @Test("a request an older list left out comes back with the next one")
    func staleListLosesNothing() {
        let laptop = Fixture.proposal(Fixture.laptopID, name: "Laptop")
        let asked = SyncModelPairingTests.withDeckInSight.applying(
            .pairingRequested(Fixture.proposal()), now: Fixture.now
        )
        .model
        .applying(.pairingRequested(laptop), now: Fixture.now).model
        let stale = asked.applying(
            .refreshed(Fixture.document(pairingRequests: [Fixture.proposal()])), now: Fixture.now
        ).model
        let current = stale.applying(
            .refreshed(Fixture.document(pairingRequests: [Fixture.proposal(), laptop])), now: Fixture.now
        ).model
        #expect(current.prompt == asked.prompt)
        #expect(current.waiting == [laptop])

        let alone = SyncModelPairingTests.withDeckInSight.applying(
            .refreshed(Fixture.document(pairingRequests: [laptop])), now: Fixture.now
        ).model
        #expect(alone.prompt?.deviceID == Fixture.laptopID)
    }
}
