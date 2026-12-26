import CGtk4
import Foundation
import SkrepkaCore
import SkrepkaIPC

/// The scrolling list of rows.
///
/// Wraps a `GtkListBox` in a `GtkScrolledWindow` and rebuilds its rows from the
/// documents it is handed, attaching each row's hover, click and right-click so
/// the window never has to map a widget back to an entry — the row's own
/// callbacks carry its content hash. Selection is driven from outside, by index,
/// and revealed by nudging the scroll adjustment, because the window handles the
/// arrow keys itself and GTK's list does not scroll on a selection it did not
/// make.
final class PickerListView {
    let scroller: UnsafeMutablePointer<GtkWidget>
    private let scrollBox: OpaquePointer
    private let listWidget: UnsafeMutablePointer<GtkWidget>
    private let list: OpaquePointer
    private let menu: PickerContextMenu
    /// The rows on screen, in order.
    private var built: [PickerRowView.Content] = [] { didSet { layOut() } }
    /// Each row's subtitle line, by hash, for a transfer to switch in place.
    /// Replaced whole by ``setRows(_:)``, which is what removes
    /// the rows these point into.
    private var transferSlots: [String: PickerTransferSlot] = [:]
    /// The fractions last shown, so rows built afterwards start in step.
    private var transferFractions: [String: Double] = [:]
    /// The sizes rows are built at — the interface size in force.
    var metrics = PaletteMetrics.standard { didSet { layOut() } }
    /// Where the rows on screen are. Kept, because every scroll event asks.
    private(set) var layout = PickerRowLayout(heights: [], padding: 0)

    /// A single click chooses the row.
    var onActivate: ((String) -> Void)?
    /// The pointer entered a row.
    var onHover: ((String) -> Void)?
    /// The list scrolled, or its rows or its height changed what is in view.
    var onViewChanged: (() -> Void)?
    /// Context-menu items, given the row's hash.
    var onPin: ((String) -> Void)?
    var onCopyPlain: ((String) -> Void)?
    var onDelete: ((String) -> Void)?
    /// The list was scrolled to its bottom edge.
    var onEndReached: (() -> Void)?

    /// Builds an empty list, or nil when GTK refuses a widget.
    init?() {
        guard let listWidget = gtk_list_box_new(),
            let list = skrepka_as_list_box(listWidget),
            let scroller = gtk_scrolled_window_new(),
            let scrollBox = skrepka_as_scrolled_window(scroller),
            let menu = PickerContextMenu()
        else { return nil }
        gtk_list_box_set_selection_mode(list, GTK_SELECTION_SINGLE)
        gtk_widget_add_css_class(listWidget, "skrepka-list")
        gtk_scrolled_window_set_policy(scrollBox, GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC)
        gtk_scrolled_window_set_child(scrollBox, listWidget)
        gtk_widget_set_vexpand(scroller, 1)
        self.scroller = scroller
        self.scrollBox = scrollBox
        self.listWidget = listWidget
        self.list = list
        self.menu = menu
        wireMenu()
        if let adjustment = gtk_scrolled_window_get_vadjustment(scrollBox) {
            for signal in ["value-changed", "changed"] {
                GtkSignal.connect(UnsafeMutableRawPointer(adjustment), signal) { [weak self] in
                    self?.onViewChanged?()
                }
            }
        }
        PickerRowSignals.onBottomEdge(scrollBox) { [weak self] in self?.onEndReached?() }
    }

    private func wireMenu() {
        menu.installActions(on: listWidget)
        menu.onPin = { [weak self] hash in self?.onPin?(hash) }
        menu.onCopyPlain = { [weak self] hash in self?.onCopyPlain?(hash) }
        menu.onDelete = { [weak self] hash in self?.onDelete?(hash) }
        menu.onClosed = { [weak self] in self?.onMenuClosed?() }
    }

    private func layOut() { layout = metrics.layout(of: built.map(\.row)) }

    /// The places of the rows in view.
    var rowsInView: Range<Int> {
        guard let adjustment = gtk_scrolled_window_get_vadjustment(scrollBox) else { return 0..<0 }
        return layout.rowsInView(
            offset: gtk_adjustment_get_value(adjustment),
            height: gtk_adjustment_get_page_size(adjustment))
    }

    /// Shows `rows`: appends the new ones when they only extend the list, and
    /// rebuilds every one otherwise.
    ///
    /// - Parameter rows: What to show, in order.
    func setRows(_ rows: [PickerRowView.Content]) {
        let start = PickerPaging.appendStart(built: built.map(\.document), next: rows.map(\.document))
        let kept = zip(built, rows).allSatisfy { $0.row == $1.row } ? start ?? 0 : 0
        if kept == 0 {
            gtk_list_box_remove_all(list)
            transferSlots = [:]
        }
        built = rows
        for (index, content) in rows.enumerated().dropFirst(kept) {
            guard let row = gtk_list_box_row_new() else { continue }
            attach(row, hash: content.document.contentHash)
            gtk_list_box_append(list, row)
            fill(index)
        }
    }

    /// Redraws one row in place, leaving the others and the scroll position
    /// alone. Nothing happens when the entry is not in the list.
    ///
    /// - Parameter content: The row's new content.
    func update(_ content: PickerRowView.Content) {
        let hash = content.document.contentHash
        guard let index = built.firstIndex(where: { $0.document.contentHash == hash }) else { return }
        built[index] = content
        fill(index)
    }

    /// Puts what a row says and leads with into its widget.
    ///
    /// - Parameter index: The row's place.
    private func fill(_ index: Int) {
        let content = built[index]
        guard let row = gtk_list_box_get_row_at_index(list, Int32(index)),
            let body = PickerRowView.make(content, index: index, metrics: metrics)
        else { return }
        gtk_list_box_row_set_child(row, body.widget)
        let hash = content.document.contentHash
        transferSlots[hash] = body.transfer
        body.transfer.show(transferFractions[hash])
    }

    /// Whether the entry `hash` is pinned.
    private func isPinned(_ hash: String) -> Bool {
        built.first { $0.document.contentHash == hash }?.document.isPinned ?? false
    }

    /// Switches each row between its subtitle and a progress bar, in place.
    /// `fractions` names every entry whose bytes are arriving; a row not in it
    /// shows its subtitle.
    func showTransfers(_ fractions: [String: Double]) {
        let changed = Set(transferFractions.keys).union(fractions.keys)
        transferFractions = fractions
        for hash in changed {
            // Bound first, never `transferSlots[hash]?.show(…)`. Swift 6.3 and
            // 6.4 miscompile that at -Onone for a struct of raw pointers like
            // the slot: the chain goes through the dictionary's `_modify`, and
            // `show` runs on garbage when no row has `hash` — a transfer that
            // lands before the first history, or for an entry a search hides —
            // handing GTK a wild pointer. Release builds are unaffected.
            guard let slot = transferSlots[hash] else { continue }
            slot.show(fractions[hash])
        }
    }

    /// Wires one row's hover, click and right-click to report its hash.
    private func attach(_ row: UnsafeMutablePointer<GtkWidget>, hash: String) {
        if let motion = gtk_event_controller_motion_new() {
            PickerRowSignals.onEnter(motion) { [weak self] in self?.onHover?(hash) }
            gtk_widget_add_controller(row, motion)
        }
        if let click = gtk_gesture_click_new() {
            gtk_gesture_single_set_button(skrepka_as_gesture_single(click), 1)
            PickerRowSignals.onPressed(click) { [weak self] _, _ in self?.onActivate?(hash) }
            gtk_widget_add_controller(row, click)
        }
        if let secondary = gtk_gesture_click_new() {
            gtk_gesture_single_set_button(skrepka_as_gesture_single(secondary), 3)
            PickerRowSignals.onPressed(secondary) { [weak self] xCoordinate, yCoordinate in
                guard let self else { return }
                self.menu.open(
                    hash: hash,
                    pinned: self.isPinned(hash),
                    over: row,
                    x: xCoordinate,
                    y: yCoordinate)
            }
            gtk_widget_add_controller(row, secondary)
        }
    }

    /// Whether a row's context menu still hangs from its row.
    var isMenuOpen: Bool { menu.isOpen }
    /// Takes the context menu down, before the rows are rebuilt under it.
    func dismissMenu() { menu.dismiss() }
    /// Called once a row's context menu has closed.
    var onMenuClosed: (() -> Void)?

    /// Opens the context menu on the selected row — the keyboard path to it.
    func openMenuForSelection() {
        guard let row = gtk_list_box_get_selected_row(list), let rowWidget = skrepka_row_as_widget(row)
        else { return }
        let index = Int(gtk_list_box_row_get_index(row))
        let document = built[index].document
        menu.open(hash: document.contentHash, pinned: document.isPinned, over: rowWidget, x: 24, y: 24)
    }

    /// Selects the row at `index`, or none, scrolling to it when `revealing`.
    func select(index: Int?, reveal revealing: Bool) {
        guard let index, let row = gtk_list_box_get_row_at_index(list, Int32(index)) else {
            gtk_list_box_unselect_all(list)
            return
        }
        gtk_list_box_select_row(list, row)
        if revealing { reveal(row, at: index) }
    }

    func scrollToTop() {
        guard let adjustment = gtk_scrolled_window_get_vadjustment(scrollBox) else { return }
        gtk_adjustment_set_value(adjustment, gtk_adjustment_get_lower(adjustment))
    }

    /// Scrolls the least amount that brings the row at `index` fully into view.
    private func reveal(_ row: UnsafeMutablePointer<GtkListBoxRow>, at index: Int) {
        guard let adjustment = gtk_scrolled_window_get_vadjustment(scrollBox) else { return }
        let (top, height) = span(of: row, at: index)
        let value = gtk_adjustment_get_value(adjustment)
        let page = gtk_adjustment_get_page_size(adjustment)
        if top < value {
            gtk_adjustment_set_value(adjustment, top)
        } else if top + height > value + page {
            gtk_adjustment_set_value(adjustment, top + height - page)
        }
    }

    /// Where the row at `index` is in the list. One added this frame has no
    /// bounds yet, so its place is worked out.
    private func span(
        of row: UnsafeMutablePointer<GtkListBoxRow>, at index: Int
    ) -> (top: Double, height: Double) {
        var bounds = graphene_rect_t()
        guard let widget = skrepka_row_as_widget(row), gtk_widget_get_height(widget) > 0,
            gtk_widget_compute_bounds(widget, listWidget, &bounds) != 0
        else {
            return (Double(layout.tops[index]), Double(layout.heights[index]))
        }
        return (Double(bounds.origin.y), Double(bounds.size.height))
    }
}
