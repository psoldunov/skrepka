import SkrepkaCore
import SkrepkaIPC

/// What the picker is showing: the page the daemon last sent, the query, and
/// the selection among its rows, as a pure value.
///
/// ``PickerSelection`` decides where the selection goes. This ties it to the
/// daemon's documents, and ``handling(_:)`` turns a decoded key press into the
/// next model and the one thing to ask the daemon, which keeps the whole
/// keyboard contract testable without a display.
struct PickerModel: Equatable, Sendable {
    private(set) var rows: [ClipDocument]
    /// How many entries the daemon holds, or matched the query — more than
    /// ``rows`` when they are one page of it.
    private(set) var total: Int
    private(set) var query = ""
    /// The selection among ``rows``, by content hash.
    var selection: PickerSelection<String>

    /// A fresh opening on `page` of the history.
    init(_ page: HistoryDocument = HistoryDocument(clips: [], total: 0)) {
        rows = page.clips
        total = page.total
        selection = PickerSelection(rows: page.clips.map(\.contentHash))
    }

    /// Whether a reply to `query` — blank for the history — is drawn now.
    /// Nothing is while the picker is hidden: opening it draws the cached
    /// history, and building rows nobody sees stalls GTK's loop thread.
    func draws(replyTo query: String, isVisible: Bool) -> Bool {
        isVisible && query == self.query
    }

    /// Records what is in the search field. The rows stay until a reply lands,
    /// so the list does not blank while the daemon is thinking, but none of
    /// them is selected.
    ///
    /// - Parameter query: The search field's text.
    /// - Returns: The model awaiting its reply, or unchanged for the same query.
    func searching(for query: String) -> PickerModel {
        guard query != self.query else { return self }
        var next = self
        next.query = query
        next.selection = selection.searching()
        return next
    }

    /// Holds a reply to ``query``: its first results, or a refresh of them.
    ///
    /// - Parameter page: The daemon's reply.
    /// - Returns: The model of it.
    func showing(_ page: HistoryDocument) -> PickerModel {
        var next = self
        next.rows = page.clips
        next.total = page.total
        next.selection = selection.showing(page.clips.map(\.contentHash))
        return next
    }

    /// Drops a deleted row ahead of the daemon's confirmation.
    ///
    /// - Parameter hash: The entry's content hash.
    /// - Returns: The model without it.
    func removing(hash: String) -> PickerModel {
        var next = self
        next.rows.removeAll { $0.contentHash == hash }
        next.total -= rows.count - next.rows.count
        next.selection = selection.removing(hash)
        return next
    }

    // MARK: - Commands

    /// The next model and the one thing to ask the daemon for a decoded press.
    ///
    /// - Parameter command: The press.
    /// - Returns: The model with the selection moved, and the effect of a key
    ///   that acts. A key that acts on the selection does nothing without one.
    func handling(_ command: PickerCommand) -> (model: PickerModel, effect: PickerEffect?) {
        let selected = selection.index.map { rows[$0] }
        switch command {
        case .move(let move):
            var next = self
            next.selection = selection.moving(move)
            return (next, nil)
        case .dismiss:
            return (self, .dismiss)
        case .choose(let style):
            return (self, selected.map { .choose(hash: $0.contentHash, style: style.copyStyle) })
        case .chooseRow(let index):
            guard rows.indices.contains(index) else { return (self, nil) }
            return (self, .choose(hash: rows[index].contentHash, style: .rich))
        case .togglePin:
            return (self, selected.map { .setPinned(hash: $0.contentHash, pinned: !$0.isPinned) })
        case .deleteSelection:
            return (self, selected.map { .delete(hash: $0.contentHash) })
        case .type:
            return (self, nil)
        }
    }
}

/// The single side effect a decoded key press asks of the daemon.
enum PickerEffect: Equatable, Sendable {
    /// Put an entry on the clipboard and close.
    case choose(hash: String, style: CopyStyle)
    /// Pin or unpin an entry, leaving the picker open.
    case setPinned(hash: String, pinned: Bool)
    /// Delete an entry, leaving the picker open.
    case delete(hash: String)
    /// Close without acting.
    case dismiss
}

extension PasteStyle {
    /// The wire copy style this paste style asks the daemon for.
    var copyStyle: CopyStyle {
        switch self {
        case .rich: .rich
        case .plainText: .plain
        }
    }
}
