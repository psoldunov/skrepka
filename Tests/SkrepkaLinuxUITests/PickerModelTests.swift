import Foundation
import SkrepkaCore
import SkrepkaIPC
import Testing

@testable import SkrepkaLinuxUI

/// The keyboard contract as a value: one effect per acting key, on the entry
/// the selection names. Where the selection goes is `PickerSelectionTests`'.
struct PickerModelTests {
    /// One page of text entries; "b" is pinned.
    ///
    /// - Parameters:
    ///   - hashes: Their content hashes.
    ///   - total: What the daemon holds, when that is more.
    /// - Returns: The page.
    private func page(_ hashes: [String], total: Int? = nil) -> HistoryDocument {
        let clips = hashes.map {
            ClipDocument(
                contentHash: $0,
                preview: $0,
                kind: "text",
                isPinned: $0 == "b",
                createdAt: Date(timeIntervalSince1970: 0),
                byteCount: nil,
                representations: [])
        }
        return HistoryDocument(clips: clips, total: total ?? clips.count)
    }

    private var model: PickerModel { PickerModel(page(["a", "b", "c"])) }

    @Test("Return pastes the top hit of a new query, even when the old row still matches")
    func returnPastesTheTopHit() {
        let results = model.searching(for: "x").showing(page(["c", "a"])).model
        #expect(results.handling(.choose(.rich)).effect == .choose(hash: "c", style: .rich))
    }

    @Test("between typing and the reply no key acts on the rows of the query before")
    func nothingToActOnWhileSearching() {
        let waiting = model.searching(for: "x")
        #expect(waiting.selection.index == nil)
        for command in [
            PickerCommand.choose(.rich), .chooseRow(index: 1), .togglePin, .deleteSelection,
        ] {
            #expect(waiting.handling(command).effect == nil)
            #expect(waiting.handling(.move(.down)).model.handling(command).effect == nil)
        }
    }

    @Test(
        "a choice made during a search runs once, on the results it waited for",
        arguments: [
            (.choose(.rich), .choose(hash: "c", style: .rich)),
            (.choose(.plainText), .choose(hash: "c", style: .plain)),
            (.chooseRow(index: 1), .choose(hash: "a", style: .rich)),
            (.chooseRow(index: 2), nil),
        ] as [(PickerCommand, PickerEffect?)])
    func aChoiceWaits(command: PickerCommand, effect: PickerEffect?) {
        let answered = model.searching(for: "x").handling(command).model.showing(page(["c", "a"]))
        #expect(answered.effect == effect)
        #expect(answered.model.showing(page(["new", "c", "a"])).effect == nil)
    }

    @Test("a choice whose search finds nothing is not kept for a later capture")
    func aChoiceOfNothing() {
        let answered = model.searching(for: "x").handling(.choose(.rich)).model.showing(page([]))
        #expect(answered.effect == nil)
        #expect(answered.model.showing(page(["a"])).effect == nil)
        #expect(answered.model.handling(.choose(.rich)).model.showing(page(["a"])).effect == nil)
    }

    @Test("any other key, a new query and a click each drop a waiting choice, and a later choice replaces it")
    func droppingAChoice() {
        let waiting = model.searching(for: "x").handling(.choose(.rich)).model
        for command in [PickerCommand.move(.down), .togglePin, .deleteSelection, .dismiss, .type] {
            #expect(waiting.handling(command).model.showing(page(["c", "a"])).effect == nil)
        }
        #expect(waiting.searching(for: "xy").showing(page(["c", "a"])).effect == nil)
        #expect(waiting.forgettingChoice().showing(page(["c", "a"])).effect == nil)
        let replaced = waiting.handling(.chooseRow(index: 1)).model
        #expect(replaced.showing(page(["c", "a"])).effect == .choose(hash: "a", style: .rich))
    }

    @Test("reporting the query already held does not start a search")
    func theSameQueryIsNoSearch() {
        #expect(model.searching(for: "") == model)
    }

    @Test("a refresh of the same query keeps the selected entry")
    func aRefreshKeepsTheSelection() {
        let selected = model.handling(.move(.down)).model.showing(page(["new", "a", "b"])).model
        #expect(selected.handling(.choose(.plainText)).effect == .choose(hash: "b", style: .plain))
    }

    @Test func chooseRowByIndex() {
        #expect(model.handling(.chooseRow(index: 2)).effect == .choose(hash: "c", style: .rich))
        #expect(model.handling(.chooseRow(index: 3)).effect == nil)
    }

    @Test func togglePinFlipsCurrentState() {
        #expect(model.handling(.togglePin).effect == .setPinned(hash: "a", pinned: true))
        let onB = model.handling(.move(.down)).model
        #expect(onB.handling(.togglePin).effect == .setPinned(hash: "b", pinned: false))
    }

    @Test func deleteSelectionYieldsDeleteEffect() {
        #expect(model.handling(.move(.down)).model.handling(.deleteSelection).effect == .delete(hash: "b"))
    }

    @Test func dismissIsAnEffect() {
        #expect(PickerModel().handling(.dismiss).effect == .dismiss)
    }

    @Test func typeChangesNothing() {
        let (after, effect) = model.handling(.type)
        #expect(after == model)
        #expect(effect == nil)
    }

    @Test("a deleted row leaves the list and the total at once")
    func removing() {
        let after = PickerModel(page(["a", "b", "c"], total: 9812)).removing(hash: "a")
        #expect(after.rows.map(\.contentHash) == ["b", "c"])
        #expect(after.total == 9811)
        #expect(after.handling(.choose(.rich)).effect == .choose(hash: "b", style: .rich))
        #expect(after.removing(hash: "gone") == after)
    }

    @Test("a reply that changes nothing leaves the model equal, and one with a new total does not")
    func whatNeedsDrawing() {
        #expect(model.showing(page(["a", "b", "c"])).model == model)
        #expect(model.showing(page(["a", "b", "c"], total: 300)).model != model)
        #expect(model.showing(page(["a", "b"])).model != model)
    }

    @Test("a visible picker draws only the reply to what the field holds, and a hidden one none")
    func draws() {
        let searching = model.searching(for: "abc")
        #expect(model.draws(replyTo: "", isVisible: true))
        #expect(searching.draws(replyTo: "abc", isVisible: true))
        #expect(!searching.draws(replyTo: "ab", isVisible: true))
        #expect(!searching.draws(replyTo: "", isVisible: true))
        #expect(!searching.draws(replyTo: "abc", isVisible: false))
    }

    @Test("a page held under a row menu leaves the rows alone, and the newest one is drawn")
    func heldUnderAMenu() {
        let held = model.holding(page(["d", "a"])).holding(page(["e", "a"]))
        #expect(held.rows == model.rows)
        #expect(held.selection == model.selection)
        #expect(held.heldPage == page(["e", "a"]))
        #expect(held.showing(page(["e", "a"])).model.heldPage == nil)
    }

    @Test("a new query drops the page held for the one before")
    func aNewQueryDropsTheHeldPage() {
        #expect(model.holding(page(["d"])).searching(for: "x").heldPage == nil)
    }
}
