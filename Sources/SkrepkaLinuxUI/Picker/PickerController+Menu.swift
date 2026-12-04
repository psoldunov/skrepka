// Opening the row menu from code, apart from the controller for length alone.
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
}
