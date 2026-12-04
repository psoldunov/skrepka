import SkrepkaIPC

/// How much of the blank history one opening of the picker draws, and when it
/// asks for more.
///
/// Image rows have no searchable text, so one past the first page is reached
/// only by scrolling to it: the end of the list asks the daemon again with a
/// page more.
struct PickerPaging: Equatable, Sendable {
    /// The most rows drawn.
    var limit = PickerLink.rowLimit

    /// What to ask for once the end of the list is reached.
    ///
    /// - Parameters:
    ///   - shown: The rows on screen.
    ///   - total: The entries the daemon holds.
    ///   - query: What the search field holds.
    /// - Returns: The longer paging, or nil under a search or with nothing more
    ///   to show.
    func afterEnd(shown: Int, total: Int, query: String) -> PickerPaging? {
        guard query.isEmpty, shown < total else { return nil }
        return PickerPaging(limit: UInt32(clamping: shown) + PickerLink.rowLimit)
    }

    /// Cuts a history reply to ``limit``: one asked for by an earlier opening,
    /// or the cached copy of it, is longer than a fresh opening draws.
    ///
    /// - Parameter history: The daemon's reply.
    /// - Returns: Its first ``limit`` entries, with the same total.
    func page(of history: HistoryDocument) -> HistoryDocument {
        HistoryDocument(clips: Array(history.clips.prefix(Int(limit))), total: history.total)
    }

    /// Where appending can start, so a further page keeps the rows already
    /// built, and with them the scroll position.
    ///
    /// - Parameters:
    ///   - built: The rows the list holds.
    ///   - next: The rows it is asked to hold.
    /// - Returns: The index of the first new row, or nil when the list has to
    ///   be rebuilt.
    static func appendStart(built: [ClipDocument], next: [ClipDocument]) -> Int? {
        guard !built.isEmpty, next.count > built.count, next.starts(with: built) else { return nil }
        return built.count
    }
}
