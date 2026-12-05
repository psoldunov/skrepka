import CGtk4
import Foundation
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
    /// Row index → content hash, so the selected row's menu can be opened by
    /// key without threading the hash back out of the widget.
    private var rowHashes: [String] = []
    private var pinnedByHash: [String: Bool] = [:]
    /// The documents the rows were built from, and the tiles they lead with,
    /// for a longer list to extend while neither has changed.
    private var built: [ClipDocument] = []
    private var builtTiles: [PickerTile] = []
    /// Each row's subtitle line, by hash, for a transfer to switch in place.
    /// Replaced whole by ``setRows(_:text:visual:)``, which is what removes
    /// the rows these point into.
    private var transferSlots: [String: PickerTransferSlot] = [:]
    /// The fractions last shown, so rows built afterwards start in step.
    private var transferFractions: [String: Double] = [:]
    /// The sizes rows are built at — the interface size in force.
    var metrics = PaletteMetrics.standard

    /// A single click chooses the row.
    var onActivate: ((String) -> Void)?
    /// The pointer entering a row selects it — once the pointer has moved.
    var onHover: ((String) -> Void)?
    /// The pointer actually moved over the list, so hover may select now.
    var onPointerMoved: (() -> Void)?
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
        wireMotion()
        PickerRowSignals.onBottomEdge(scrollBox) { [weak self] in self?.onEndReached?() }
    }

    private func wireMenu() {
        menu.installActions(on: listWidget)
        menu.onPin = { [weak self] hash in self?.onPin?(hash) }
        menu.onCopyPlain = { [weak self] hash in self?.onCopyPlain?(hash) }
        menu.onDelete = { [weak self] hash in self?.onDelete?(hash) }
        menu.onClosed = { [weak self] in self?.onMenuClosed?() }
    }

    /// A list-wide motion controller arms hover: a pointer already inside when
    /// the surface maps emits a crossing but no motion, so the row under it is
    /// not selected until the pointer truly moves.
    private func wireMotion() {
        guard let motion = gtk_event_controller_motion_new() else { return }
        PickerRowSignals.onMotion(motion) { [weak self] in self?.onPointerMoved?() }
        gtk_widget_add_controller(listWidget, motion)
    }

    /// Shows `documents`: appends the new rows when they only extend the list,
    /// and rebuilds every row otherwise.
    ///
    /// - Parameters:
    ///   - documents: The rows to show, in order.
    ///   - text: The words of a row.
    ///   - visual: What a row leads with, and its cached pictures, front first.
    /// - Returns: Whether the rows already built were kept.
    func setRows(
        _ documents: [ClipDocument],
        text: (ClipDocument) -> PickerRowText,
        visual: (ClipDocument) -> PickerRowView.Visual
    ) -> Bool {
        let visuals = documents.map(visual)
        let tiles = visuals.map { $0.tile }
        let start = PickerPaging.appendStart(built: built, next: documents).flatMap {
            tiles.starts(with: builtTiles) ? $0 : nil
        }
        if start == nil {
            gtk_list_box_remove_all(list)
            transferSlots = [:]
        }
        built = documents
        builtTiles = tiles
        rowHashes = documents.map(\.contentHash)
        pinnedByHash = Dictionary(documents.map { ($0.contentHash, $0.isPinned) }) { first, _ in first }
        for (index, document) in documents.enumerated().dropFirst(start ?? 0) {
            guard
                let row = PickerRowView.make(
                    document,
                    text: text(document),
                    index: index,
                    visual: visuals[index],
                    metrics: metrics
                )
            else { continue }
            let hash = document.contentHash
            attach(row.row, hash: hash)
            gtk_list_box_append(list, row.row)
            transferSlots[hash] = row.transfer
            row.transfer.show(transferFractions[hash])
        }
        return start != nil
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
                    pinned: self.pinnedByHash[hash] ?? false,
                    over: row,
                    x: xCoordinate,
                    y: yCoordinate)
            }
            gtk_widget_add_controller(row, secondary)
        }
    }

    /// Whether a row's context menu is on screen.
    var isMenuOpen: Bool { menu.isOpen }
    /// Called once a row's context menu has closed.
    var onMenuClosed: (() -> Void)?

    /// Opens the context menu on the selected row — the keyboard path to it.
    func openMenuForSelection() {
        guard let row = gtk_list_box_get_selected_row(list), let rowWidget = skrepka_row_as_widget(row)
        else { return }
        let index = Int(gtk_list_box_row_get_index(row))
        guard rowHashes.indices.contains(index) else { return }
        let hash = rowHashes[index]
        menu.open(hash: hash, pinned: pinnedByHash[hash] ?? false, over: rowWidget, x: 24, y: 24)
    }

    /// Selects the row at `index`, or none, scrolling to it when `revealing`.
    func select(index: Int?, reveal revealing: Bool = true) {
        guard let index, let row = gtk_list_box_get_row_at_index(list, Int32(index)) else {
            gtk_list_box_unselect_all(list)
            return
        }
        gtk_list_box_select_row(list, row)
        if revealing { reveal(row) }
    }

    func scrollToTop() {
        guard let adjustment = gtk_scrolled_window_get_vadjustment(scrollBox) else { return }
        gtk_adjustment_set_value(adjustment, gtk_adjustment_get_lower(adjustment))
    }

    /// Scrolls the least amount that brings `row` fully into view.
    private func reveal(_ row: UnsafeMutablePointer<GtkListBoxRow>) {
        guard let rowWidget = skrepka_row_as_widget(row),
            let adjustment = gtk_scrolled_window_get_vadjustment(scrollBox)
        else { return }
        var bounds = graphene_rect_t()
        guard gtk_widget_compute_bounds(rowWidget, listWidget, &bounds) != 0 else { return }
        let top = Double(bounds.origin.y)
        let height = Double(bounds.size.height)
        let value = gtk_adjustment_get_value(adjustment)
        let page = gtk_adjustment_get_page_size(adjustment)
        if top < value {
            gtk_adjustment_set_value(adjustment, top)
        } else if top + height > value + page {
            gtk_adjustment_set_value(adjustment, top + height - page)
        }
    }
}
