import SkrepkaIPC

// What the row menu asks of the controller, apart from it for length alone.
extension PickerController {
    /// Opens the context menu on the selected row — the app shell can bind it to a Menu key.
    public func openMenuForSelection() { window.panel.list.openMenuForSelection() }

    /// Opens the context menu after a short delay, once the surface has mapped —
    /// the demo uses it to screenshot the menu, which a right-click cannot be
    /// synthesised to trigger under the headless harness.
    public func openMenuForSelection(afterSeconds seconds: UInt32) {
        menuTimer = LoopTimer(seconds: seconds) { [weak self] in
            self?.window.panel.list.openMenuForSelection()
            self?.menuTimer?.cancel()
        }
    }

    /// Toggles a row's pin from the context menu, reading its current state.
    func pin(_ hash: String) {
        guard let document = model.rows.first(where: { $0.contentHash == hash }) else { return }
        link.setPinned(hash: hash, pinned: !document.isPinned)
    }

    /// Removes a row at once and asks the daemon to delete its entry.
    ///
    /// The menu goes first, so that a page it was holding back is drawn before
    /// the row is taken out of it rather than after.
    ///
    /// - Parameter hash: The entry's content hash.
    func delete(_ hash: String) {
        window.panel.list.dismissMenu()
        window.panel.footer.showError(nil)
        model = model.removing(hash: hash)
        render(rebuild: true)
        link.delete(hash: hash)
    }

    /// Draws the page that waited for the row menu to close, if one did.
    func drawHeldPage() {
        guard isVisible, let page = model.heldPage else { return }
        apply(page)
    }
}
