import SkrepkaIPC
import Testing

@testable import SkrepkaLinuxUI

/// Only the newest choice's own copy reply may close the picker and paste.
@Suite("Picker: which copy reply completes", .timeLimit(.minutes(1)))
struct PickerChoiceTests {
    @Test("an earlier opening's reply, arriving first, does not complete the newer choice")
    func earlierReplyIsRefused() {
        let first = PickerChoice().choosing()
        let second = first.settled().choosing()

        #expect(!second.completes(first.latest, isVisible: true))
        #expect(second.completes(second.latest, isVisible: true))
    }

    @Test("a second choice in one opening supersedes the first")
    func secondChoiceSupersedes() {
        let first = PickerChoice().choosing()
        let second = first.choosing()

        #expect(!second.completes(first.latest, isVisible: true))
        #expect(second.completes(second.latest, isVisible: true))
    }

    @Test("a dismissed picker completes nothing")
    func dismissed() {
        let choice = PickerChoice().choosing()

        #expect(!choice.completes(choice.latest, isVisible: false))
    }

    @Test("a reopened picker, or an answered choice, awaits nothing")
    func settled() {
        let choice = PickerChoice().choosing()

        #expect(!choice.settled().completes(choice.latest, isVisible: true))
    }

    @Test("each copy reply carries the id of the choice that asked for it, in order")
    func repliesCarryTheirChoice() async throws {
        let daemon = PagedDaemon()
        let (stream, sink) = AsyncStream<Int>.makeStream()
        var next = stream.makeAsyncIterator()
        let link = PickerLink(
            connect: { daemon },
            report: { event in
                if case .copied(let choice, _) = event { sink.yield(choice) }
            })
        await link.start(retryingAfter: .seconds(60))

        link.copy(hash: "a", style: .rich, choice: 7)
        link.copy(hash: "b", style: .rich, choice: 8)

        #expect(await next.next() == 7)
        #expect(await next.next() == 8)
        await link.shutdown()
    }
}
