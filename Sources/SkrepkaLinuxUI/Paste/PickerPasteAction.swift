enum PickerPasteAction {
    /// Hides the picker and, when `isAutomatic`, pastes through `paster` once
    /// `afterModifiersReleased` runs what it is given.
    static func complete(
        isAutomatic: Bool,
        paster: (any PasteHandling)?,
        afterModifiersReleased: (@escaping () -> Void) -> Void = { $0() },
        hide: @escaping () -> Void
    ) {
        guard isAutomatic else {
            hide()
            return
        }
        afterModifiersReleased {
            hide()
            paster?.paste()
        }
    }
}
