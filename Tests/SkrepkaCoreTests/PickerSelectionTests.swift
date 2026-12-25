import Testing

@testable import SkrepkaCore

@Suite("Picker selection")
struct PickerSelectionTests {
    private let list = PickerSelection(rows: ["a", "b", "c"])

    @Test("a fresh opening selects the top row and leaves the list where it is")
    func opening() {
        #expect(list.selected == "a")
        #expect(!list.needsReveal)
        #expect(PickerSelection<String>().selected == nil)
    }

    // MARK: - A new query

    @Test("the first results of a query select the top hit, even when the old row still matches")
    func aNewQuerySelectsItsTopResult() {
        let results = list.moving(.down).searching().showing(["c", "a", "b"])
        #expect(results.selected == "c")
        #expect(results.needsReveal)
    }

    @Test("nothing is selected between typing and the results, whatever is pressed or hovered")
    func nothingIsSelectedWhileSearching() {
        let waiting = list.pointerMoved(toX: 0, y: 0).pointerMoved(toX: 9, y: 0).searching()
        #expect(waiting.selected == nil)
        #expect(waiting.moving(.down).selected == nil)
        let hovered = waiting.pointerMoved(toX: 0, y: 0).pointerMoved(toX: 9, y: 0).hovering(over: "b")
        #expect(hovered.selected == nil)
        #expect(hovered.showing(["c", "b"]).selected == "c")
    }

    @Test("a row deleted while results are on their way does not stand in for them")
    func removingWhileSearching() {
        let waiting = list.searching().removing("a")
        #expect(waiting.rows == ["b", "c"])
        #expect(waiting.selected == nil)
        #expect(waiting.showing(["c", "b"]).selected == "c")
    }

    @Test("a query without matches selects nothing, and the next one its top hit")
    func emptyResults() {
        let none = list.searching().showing([])
        #expect(none.selected == nil)
        #expect(none.moving(.last).selected == nil)
        #expect(none.searching().showing(["b", "a"]).selected == "b")
    }

    // MARK: - A list changing underneath

    @Test("the selection follows its row when a capture or a pin moves it, without scrolling")
    func followsTheRow() {
        let moved = list.moving(.down).showing(["new", "c", "a", "b"])
        #expect(moved.selected == "b")
        #expect(moved.index == 3)
        #expect(!moved.needsReveal)
    }

    @Test(
        "a selected row that is gone passes the selection to its neighbour",
        arguments: [
            ("a", ["b", "c"], "b"),
            ("b", ["a", "c"], "c"),
            ("c", ["a", "b"], "b"),
            ("b", ["c", "a"], "c"),
            ("b", ["x", "y"], "x"),
        ])
    func passesToTheNeighbour(selected: String, rows: [String], neighbour: String) throws {
        let steps = try #require(list.rows.firstIndex(of: selected))
        let start = (0..<steps).reduce(list) { selection, _ in selection.moving(.down) }
        #expect(start.showing(rows).selected == neighbour)
    }

    @Test("a run of deletes walks down the list, then back up it, then empties it")
    func runOfDeletes() {
        let first = list.moving(.down).removing("b")
        #expect(first.selected == "c")
        #expect(first.removing("c").selected == "a")
        #expect(first.removing("c").removing("a").selected == nil)
    }

    @Test("deleting another row leaves the selection alone")
    func deletingAnotherRow() {
        #expect(list.moving(.last).removing("a").selected == "c")
    }

    // MARK: - The keyboard

    @Test("moves stop at the ends, and a page is eight rows")
    func moves() {
        let long = PickerSelection(rows: Array(0..<20))
        #expect(long.moving(.up).selected == 0)
        #expect(long.moving(.pageDown).selected == 8)
        #expect(long.moving(.pageDown).moving(.pageDown).moving(.pageDown).selected == 19)
        #expect(long.moving(.last).moving(.down).selected == 19)
        #expect(long.moving(.last).moving(.pageUp).selected == 11)
        #expect(long.moving(.last).moving(.first).selected == 0)
        #expect(long.moving(.down).needsReveal)
    }

    // MARK: - The pointer

    @Test("hovering selects only once the pointer has travelled, and never scrolls the list")
    func hoverNeedsTravel() {
        let resting = list.moving(.down).pointerMoved(toX: 100, y: 100)
        #expect(resting.hovering(over: "c").selected == "b")
        #expect(resting.pointerMoved(toX: 103, y: 100).hovering(over: "c").selected == "b")
        let hovered = resting.pointerMoved(toX: 103, y: 103).hovering(over: "c")
        #expect(hovered.selected == "c")
        #expect(!hovered.needsReveal)
    }

    @Test("rows that move under a still pointer select nothing: a scroll, a search, a capture")
    func movingRowsDisarmHover() {
        let armed = list.pointerMoved(toX: 0, y: 0).pointerMoved(toX: 9, y: 0)
        #expect(armed.scrolled().hovering(over: "c").selected == "a")
        #expect(armed.searching().showing(["b", "c"]).hovering(over: "c").selected == "b")
        #expect(armed.showing(["new", "a", "b", "c"]).hovering(over: "c").selected == "a")
        #expect(armed.showing(["a", "b", "c"]).hovering(over: "c").selected == "c")
    }
}
