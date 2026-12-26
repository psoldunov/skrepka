import AppKit
import Foundation
import Observation
import SkrepkaCore

/// State the picker view reads and the intent it sends back.
///
/// Makes no decisions about pasteboards or windows — the coordinator owns
/// those. This is the seam that keeps the view declarative. The one piece of
/// AppKit it touches is ``pictures(for:leading:)``, which hands the list decoded
/// `NSImage`s so a row does not resolve its own.
@MainActor
@Observable
final class PickerModel {
    /// What the user has typed into the search field.
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            selection = selection.searching()
            refreshResults()
        }
    }

    /// Entries matching ``query``, best first.
    ///
    /// Stored rather than computed: the view reads it once per row, and a
    /// computed property re-ran the whole ranked filter every time — hundreds
    /// of scans of hundreds of entries inside one frame, on every keystroke.
    private(set) var results: [ClipSummary] = []

    /// Which of ``results`` is selected. Its rows are always their ids.
    private(set) var selection = PickerSelection<UUID>()

    /// Bumped every time the search field should take focus.
    ///
    /// `onAppear` is not enough: the hosting view is built and laid out before
    /// the panel is ordered front and made key, so focus set there does not
    /// stick and no keystroke ever reaches SwiftUI.
    private(set) var focusToken = 0

    /// Bumped every time the list should go back to its top, without animation.
    ///
    /// A token rather than a scroll call because only the view holds the
    /// scroll position, the same reason ``focusToken`` exists.
    private(set) var scrollResetToken = 0

    private let store: HistoryStore
    /// Read by the empty state so it can say why the list is empty rather than
    /// assuming nobody has copied anything.
    let captureHealth: CaptureHealth
    private let matcher = Matcher()
    private let thumbnails: ThumbnailCache
    private let filesStatuses: SyncedFilesStatusCache
    private let transfers: TransferProgress
    /// ``ClipSummary/lineCount`` of each row drawn so far. An entry's text never
    /// changes, unless it lists files, and those rows show no line count.
    @ObservationIgnored private var lineCounts: [UUID: Int] = [:]

    /// Sends a chosen entry back to the coordinator.
    var onChoose: ((ClipSummary, PasteStyle) -> Void)?
    var onDismiss: (() -> Void)?
    /// Fires when the result set changes shape, so the panel can resize.
    var onResultsChange: (() -> Void)?

    /// Height the panel needs for the current results.
    var desiredPanelHeight: CGFloat { PickerMetrics.panelHeight(for: results) }

    /// - Parameter fileLimit: this device's file-size limit, read each time a
    ///   row's note is worked out — a synced file row over it says so.
    init(
        store: HistoryStore,
        captureHealth: CaptureHealth,
        transfers: TransferProgress,
        fileLimit: @escaping () -> Int
    ) {
        self.captureHealth = captureHealth
        self.store = store
        self.transfers = transfers
        thumbnails = ThumbnailCache(store: store)
        filesStatuses = SyncedFilesStatusCache(store: store, fileLimit: fileLimit)
        refreshResults()
        observeStore()
    }

    var isEmpty: Bool { results.isEmpty }

    /// What a row says and leads with.
    func row(for item: ClipSummary) -> PickerRow {
        PickerRow(
            item,
            lineCount: item.kind.isFileSystemEntry ? nil : lineCount(of: item),
            filesStatus: filesStatuses.status(for: item),
            sourceApp: item.sourceBundleID.flatMap(AppNameCache.shared.displayName(forBundleID:))
        )
    }

    private func lineCount(of item: ClipSummary) -> Int {
        if let known = lineCounts[item.id] { return known }
        let count = item.lineCount
        lineCounts[item.id] = count
        return count
    }

    /// The pictures `visual` draws for a row, front first, decoded once and
    /// cached.
    ///
    /// Asked for by the list as it builds each row, so only rows that are drawn
    /// read anything: `ClipSummary` no longer carries the bytes, and a
    /// `LazyVStack` builds about twenty rows for a history of thousands.
    /// Synchronous, so a row never draws a placeholder it then replaces.
    func pictures(for item: ClipSummary, leading visual: PickerRow.Visual) -> [NSImage] {
        thumbnails.pictures(for: item, leading: visual)
    }

    /// How far a row's bytes have got on their way from a peer, from 0 to 1,
    /// or nil when nothing is arriving for it. The row draws a progress bar in
    /// place of its subtitle while this is non-nil.
    func transferFraction(for item: ClipSummary) -> Double? {
        transfers.fraction(for: item.id)
    }

    private var selectedItem: ClipSummary? { selection.index.map { results[$0] } }

    /// Called once the panel is key, to put the caret in the search field.
    func requestSearchFocus() {
        focusToken += 1
    }

    /// Called when the panel closes and again when it opens, so a stale query
    /// never greets the user and the list starts at its top.
    ///
    /// On close as well, so the list is back at the top while nobody is looking.
    /// Done only on open, the scroll back from wherever the user had left it
    /// played out in front of them as the panel appeared.
    func reset() {
        query = ""
        scrollResetToken += 1
        // Unconditional: `query` was already empty on a second open, so its
        // `didSet` does not fire, and the panel is sized from `results`.
        refreshResults()
        selection = PickerSelection(rows: selection.rows)
    }

    // MARK: - Results

    private func refreshResults() {
        results = matcher.filter(store.items, query: query)
        selection = selection.showing(results.map(\.id))
        onResultsChange?()
    }

    /// Keeps ``results`` in step with the store.
    ///
    /// The view no longer reads `store.items` itself, so nothing else would
    /// notice a capture that lands while the panel is open. `withObservationTracking`
    /// fires exactly once per change and then stops observing, which is why the
    /// handler re-arms it; the hop to the next main-actor turn is because the
    /// callback runs *before* the new value is in place.
    private func observeStore() {
        withObservationTracking {
            _ = store.items
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.refreshResults()
                self?.observeStore()
            }
        }
    }

    // MARK: - Moving the selection

    /// Moves the selection for a navigation key.
    func move(_ move: PickerMove) {
        selection = selection.moving(move)
    }

    /// The pointer entered a row.
    func hover(_ item: ClipSummary) {
        update(selection.hovering(over: item.id))
    }

    /// The pointer is at a point of the panel.
    func notePointer(at location: CGPoint) {
        update(selection.pointerMoved(toX: location.x, y: location.y))
    }

    /// The list is scrolling, from any cause.
    func noteScrolling() {
        update(selection.scrolled())
    }

    /// Stores `next` when it differs: the pointer and the scroll position report
    /// many times a second, and every store redraws the view.
    private func update(_ next: PickerSelection<UUID>) {
        if next != selection { selection = next }
    }

    /// ⌘1–9 chooses that row outright, with its formatting.
    ///
    /// - Parameter index: position in ``results``. One past the end does nothing.
    func chooseRow(at index: Int) {
        let results = results
        guard results.indices.contains(index) else { return }
        onChoose?(results[index], .rich)
    }

    func chooseSelection(style: PasteStyle = .rich) {
        guard let selectedItem else { return }
        onChoose?(selectedItem, style)
    }

    // MARK: - Row actions

    /// Store mutations refresh here rather than waiting for ``observeStore``,
    /// which lands a turn later — the caller reads ``results`` on the next line.
    func togglePin(_ item: ClipSummary) {
        store.togglePin(item.id)
        refreshResults()
    }

    func togglePinSelection() {
        guard let selectedItem else { return }
        togglePin(selectedItem)
    }

    func delete(_ item: ClipSummary) {
        store.delete(item.id)
        refreshResults()
    }

    func dismiss() {
        onDismiss?()
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
