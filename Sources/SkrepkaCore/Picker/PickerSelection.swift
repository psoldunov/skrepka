import Foundation

/// Which row of the picker is selected, through everything that can happen to
/// the list while it is open.
///
/// Works on row ids alone, so the Mac's `UUID`s and the daemon's content hashes
/// follow the same rules, and each call returns the next value.
///
/// Between ``searching()`` and the ``showing(_:)`` that answers it nothing is
/// selected: the rows on screen belong to the query before, and Return on one
/// of them would paste something the user has already typed past.
public struct PickerSelection<ID: Hashable & Sendable>: Equatable, Sendable {
    /// The rows on screen, in order.
    public private(set) var rows: [ID]
    /// Where the selected row is in ``rows``, or nil when none is.
    public private(set) var index: Int?
    /// Whether the last change is one the list should scroll to. False for a
    /// hover, which would drag the list around under the pointer, for a list
    /// that changed around a row the user is on, and for a fresh opening.
    public private(set) var needsReveal = false
    private var pointer = Pointer.unseen

    /// How far the pointer has come since the rows last moved under it.
    private enum Pointer: Equatable, Sendable {
        case unseen
        case resting(x: Double, y: Double)
        case moved
    }

    /// Travel that counts as the user moving the pointer, in points.
    private static var pointerThreshold: Double { 4 }

    /// A fresh opening on `rows`, with the top one selected.
    ///
    /// - Parameter rows: The rows on screen, in order.
    public init(rows: [ID] = []) {
        self.rows = rows
        index = rows.isEmpty ? nil : 0
    }

    /// The selected row.
    public var selected: ID? { index.map { rows[$0] } }

    // MARK: - The list

    /// A new query was typed and its results are not here yet.
    ///
    /// - Returns: The same rows with none selected.
    public func searching() -> Self {
        var next = self
        next.index = nil
        next.pointer = .unseen
        return next
    }

    /// The list now holds `rows`: the results of the latest query, or the same
    /// view after a capture, a pin, a delete or a further page.
    ///
    /// The first rows after ``searching()`` select their top one. Otherwise the
    /// selection stays on its row wherever that went, and passes to the
    /// neighbour of a row that is gone.
    ///
    /// - Parameter rows: The rows on screen, in order.
    /// - Returns: The selection among them.
    public func showing(_ rows: [ID]) -> Self {
        guard let index else {
            var next = Self(rows: rows)
            next.needsReveal = true
            return next
        }
        guard rows != self.rows else { return self }
        var next = self
        next.rows = rows
        next.pointer = .unseen
        next.index = rows.firstIndex(of: self.rows[index])
        next.needsReveal = next.index == nil
        if next.index == nil { next.index = neighbour(of: index, in: rows) }
        return next
    }

    /// The row `id` was deleted, ahead of the list that will confirm it.
    ///
    /// - Parameter id: The deleted row.
    /// - Returns: The selection without it; still none under ``searching()``.
    public func removing(_ id: ID) -> Self {
        let next = showing(rows.filter { $0 != id })
        return index == nil ? next.searching() : next
    }

    /// Where the selection goes when its row has left the list: the row that
    /// followed it, or the nearest one before it when none did.
    ///
    /// - Parameters:
    ///   - index: The place in ``rows`` of the row that is gone.
    ///   - rows: The new rows.
    /// - Returns: A place in `rows`, or nil when they are empty.
    private func neighbour(of index: Int, in rows: [ID]) -> Int? {
        let places = Dictionary(zip(rows, rows.indices)) { first, _ in first }
        let following = self.rows[index...].lazy.compactMap { places[$0] }.first
        let preceding = self.rows[..<index].reversed().lazy.compactMap { places[$0] }.first
        return following ?? preceding ?? rows.indices.first
    }

    // MARK: - The keyboard

    /// Moves the selection, stopping at the ends of the list.
    ///
    /// - Parameter move: Where to.
    /// - Returns: The moved selection; unchanged while none is selected.
    public func moving(_ move: PickerMove) -> Self {
        guard let index else { return self }
        let last = rows.count - 1
        var next = self
        next.index =
            switch move {
            case .up: max(index - 1, 0)
            case .down: min(index + 1, last)
            case .pageUp: max(index - PickerMove.pageRows, 0)
            case .pageDown: min(index + PickerMove.pageRows, last)
            case .first: 0
            case .last: last
            }
        next.needsReveal = true
        return next
    }

    // MARK: - The pointer

    /// The pointer is at a point of the window. Hovering selects only once it
    /// has travelled: the picker opens under wherever the pointer happens to
    /// rest, and the row beneath it is not one the user chose.
    ///
    /// - Parameters:
    ///   - x: Across, in coordinates that do not scroll with the list.
    ///   - y: Down, in the same.
    /// - Returns: The selection, unchanged but for whether hovering counts.
    public func pointerMoved(toX x: Double, y: Double) -> Self {
        var next = self
        switch pointer {
        case .unseen:
            next.pointer = .resting(x: x, y: y)
        case .resting(let startX, let startY):
            if hypot(x - startX, y - startY) > Self.pointerThreshold { next.pointer = .moved }
        case .moved:
            break
        }
        return next
    }

    /// The list scrolled, which slides rows under a still pointer. Hovering
    /// counts again once the pointer moves.
    ///
    /// - Returns: The selection, unchanged but for whether hovering counts.
    public func scrolled() -> Self {
        var next = self
        next.pointer = .unseen
        return next
    }

    /// The pointer entered a row.
    ///
    /// - Parameter id: The row.
    /// - Returns: The selection on it, or unchanged when hovering does not count.
    public func hovering(over id: ID) -> Self {
        guard pointer == .moved, index != nil, let hovered = rows.firstIndex(of: id) else { return self }
        var next = self
        next.index = hovered
        next.needsReveal = false
        return next
    }
}

/// A keyboard move of the picker's selection.
public enum PickerMove: Equatable, Sendable {
    case up, down, pageUp, pageDown, first, last

    /// Rows one page moves. Both pickers show nine rows of text at their
    /// tallest, so a page keeps one of them in view.
    static let pageRows = 8
}
