import SkrepkaCore
import SkrepkaIPC

// Drawing the model into the panel, apart from the controller for length alone.
extension PickerController {
    /// Draws `page`, unless it changes nothing: re-rendering identical rows would
    /// rebuild the widgets and re-commit the layer surface, and a layer surface
    /// that re-configures under a keystroke can drop it. A failure on screen is
    /// always drawn over: a reply is the daemon answering again. A page that
    /// arrives with a row's menu up is held until the menu closes.
    ///
    /// - Parameter page: The history or search results to show.
    func apply(_ page: HistoryDocument) {
        guard !window.panel.list.isMenuOpen else {
            model = model.holding(page)
            return
        }
        let (next, effect) = model.showing(page)
        guard next != model || window.panel.isShowingFailure else { return }
        let hasNewRows = next.rows != model.rows
        model = next
        render(rebuild: hasNewRows)
        perform(effect)
    }

    // MARK: - Rendering

    /// Draws the model. Rebuilding the rows takes any row menu down first.
    ///
    /// - Parameter rebuild: Whether to rebuild every row.
    func render(rebuild: Bool) {
        let panel = window.panel
        if rebuild {
            panel.list.dismissMenu()
            panel.list.setRows(model.rows.map(content(of:)))
            window.resize()
        }
        if model.rows.isEmpty {
            panel.showEmpty(model.query.isEmpty ? .noHistory : .noMatches)
        } else {
            panel.showList()
        }
        showSelection()
        requestPreviews()
        panel.searchBar.showResults(
            shown: model.rows.count, total: model.total, hasQuery: !model.query.isEmpty)
    }

    /// Highlights the selected row, scrolling to it when it asks for that.
    func showSelection() {
        window.panel.list.select(index: model.selection.index, reveal: model.selection.needsReveal)
    }
}
