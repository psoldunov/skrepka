import CGtk4

/// The one glass panel: a search row, a hairline, the list or an empty state, a
/// hairline, and the footer — the macOS `PickerView`'s single surface, stacked
/// in a box.
///
/// Holds its four pieces and exposes them so the controller can wire their
/// callbacks; it owns only the switch between the list and the empty state,
/// which share the panel's middle. In a plain window the panel carries a margin
/// so the window behind it can be transparent and hold the shadow; the overlay
/// needs none — see ``PickerStyle`` and `PaletteWindow+Overlay.swift`.
final class PickerPanel {
    let root: UnsafeMutablePointer<GtkWidget>
    let searchBar: PickerSearchBar
    let list: PickerListView
    let footer: PickerFooter
    private let emptyState: PickerEmptyState
    /// Whether the middle says the daemon could not be reached, which the next
    /// reply has to replace even when its rows are the ones already held.
    private(set) var isShowingFailure = false
    /// The pointer moved over the panel, in its coordinates, which do not
    /// scroll with the list.
    var onPointerMoved: ((Double, Double) -> Void)?
    /// A pointer button went down anywhere on the panel, before the widget under
    /// it hears of it.
    var onPressed: (() -> Void)?

    /// Builds the panel at the standard size, showing the list. Nil when GTK
    /// cannot create a widget.
    init?() {
        guard let searchBar = PickerSearchBar(),
            let list = PickerListView(),
            let footer = PickerFooter(),
            let emptyState = PickerEmptyState(),
            let root = GtkBuild.box(vertical: true, spacing: 0, classes: ["skrepka-panel"]),
            let body = GtkBuild.box(vertical: true, spacing: 0),
            let topLine = Self.hairline(),
            let bottomLine = Self.hairline()
        else { return nil }

        gtk_widget_set_vexpand(body, 1)
        GtkBuild.append(list.scroller, to: body)
        GtkBuild.append(emptyState.root, to: body)

        GtkBuild.append(searchBar.root, to: root)
        GtkBuild.append(topLine, to: root)
        GtkBuild.append(body, to: root)
        GtkBuild.append(bottomLine, to: root)
        GtkBuild.append(footer.root, to: root)

        self.searchBar = searchBar
        self.list = list
        self.footer = footer
        self.emptyState = emptyState
        self.root = root
        apply(.standard)
        showList()
        if let motion = gtk_event_controller_motion_new() {
            PickerRowSignals.onMotion(motion) { [weak self] in self?.onPointerMoved?($0, $1) }
            gtk_widget_add_controller(root, motion)
        }
        if let press = gtk_gesture_click_new() {
            gtk_gesture_single_set_button(skrepka_as_gesture_single(press), 0)
            gtk_event_controller_set_propagation_phase(press, GTK_PHASE_CAPTURE)
            PickerRowSignals.onPressed(press) { [weak self] _, _ in self?.onPressed?() }
            gtk_widget_add_controller(root, press)
        }
    }

    /// Sizes the search row, the footer, the rows and the empty state for an
    /// interface size — the chrome to exactly ``PaletteMetrics/chromeHeight``,
    /// which is what the window sizes the panel by. Rows already on screen
    /// keep their size until the list is next rebuilt.
    func apply(_ metrics: PaletteMetrics) {
        gtk_widget_set_size_request(searchBar.root, -1, metrics.searchHeight)
        gtk_widget_set_size_request(footer.root, -1, metrics.footerHeight)
        list.metrics = metrics
        emptyState.apply(metrics.scale)
    }

    /// Shows the list, hiding the empty state.
    func showList() {
        isShowingFailure = false
        gtk_widget_set_visible(list.scroller, 1)
        gtk_widget_set_visible(emptyState.root, 0)
    }

    /// Shows an empty state, hiding the list.
    func showEmpty(_ kind: PickerEmptyState.Kind) {
        if case .unreachable = kind {
            isShowingFailure = true
        } else {
            isShowingFailure = false
        }
        emptyState.show(kind)
        gtk_widget_set_visible(list.scroller, 0)
        gtk_widget_set_visible(emptyState.root, 1)
    }

    /// Redraws the empty state's mark for a dark or light desktop.
    func apply(isDark: Bool) {
        emptyState.apply(isDark: isDark)
    }

    /// A one-pixel line across the panel, or nil when GTK cannot create it.
    private static func hairline() -> UnsafeMutablePointer<GtkWidget>? {
        guard let line = GtkBuild.box(vertical: false, spacing: 0, classes: ["skrepka-hairline"]) else {
            return nil
        }
        gtk_widget_set_size_request(line, -1, 1)
        return line
    }
}
