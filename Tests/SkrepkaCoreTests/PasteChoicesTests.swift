import SkrepkaCore
import Testing

@Suite("Paste choices")
struct PasteChoicesTests {
    @Test("the latest choice writes over the clipboard it was made on")
    func latestChoiceWrites() {
        var choices = PasteChoices()
        let choice = choices.choose(changeCount: 7)

        #expect(choices.isLatest(choice))
        #expect(choices.mayWrite(choice, currentChangeCount: 7))
    }

    @Test("a choice steps aside for a newer one, before that one has written")
    func newerChoiceWins() {
        var choices = PasteChoices()
        let slow = choices.choose(changeCount: 7)
        let newer = choices.choose(changeCount: 7)

        #expect(!choices.isLatest(slow))
        #expect(!choices.mayWrite(slow, currentChangeCount: 7))
        #expect(choices.mayWrite(newer, currentChangeCount: 7))
    }

    @Test("a choice steps aside for a copy made since, and is still the latest")
    func newerCopyWins() {
        var choices = PasteChoices()
        let choice = choices.choose(changeCount: 7)

        #expect(!choices.mayWrite(choice, currentChangeCount: 8))
        #expect(choices.isLatest(choice))
    }
}
