/// Where the rows of the list are, worked out once for a set of rows and sizes
/// and asked on every scroll.
///
/// GTK knows no position for a row until it has laid it out, a frame after it
/// was added.
struct PickerRowLayout: Equatable, Sendable {
    /// The rows' heights, in order, each counting the margin around its body.
    let heights: [Int32]
    /// Each row's distance from the top of the list, in order.
    let tops: [Int32]

    /// - Parameters:
    ///   - heights: The rows' heights, in order.
    ///   - padding: The space above the first one.
    init(heights: [Int32], padding: Int32) {
        self.heights = heights
        var next = padding
        tops = heights.map { height in
            defer { next += height }
            return next
        }
    }

    /// Which rows show in the list.
    ///
    /// - Parameters:
    ///   - offset: How far the list is scrolled.
    ///   - height: How much of it shows.
    /// - Returns: The places of the rows at least partly in view.
    func rowsInView(offset: Double, height: Double) -> Range<Int> {
        let first = max(0, firstRow { $0 > offset } - 1)
        return first..<max(first, firstRow { $0 >= offset + height })
    }

    /// Finds by halves the first row whose top `isPast` accepts, as it then does
    /// every later one.
    ///
    /// - Parameter isPast: Whether a top is far enough down.
    /// - Returns: The row's place, or the number of rows when there is none.
    private func firstRow(where isPast: (Double) -> Bool) -> Int {
        var candidates = tops.indices
        while !candidates.isEmpty {
            let middle = candidates.lowerBound + candidates.count / 2
            if isPast(Double(tops[middle])) {
                candidates = candidates.lowerBound..<middle
            } else {
                candidates = (middle + 1)..<candidates.upperBound
            }
        }
        return candidates.lowerBound
    }
}
