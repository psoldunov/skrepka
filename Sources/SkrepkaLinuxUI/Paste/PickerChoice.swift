/// Which chosen entry a copy reply may still complete.
///
/// Every choice has an id that travels with the copy request and comes back in
/// its reply. Only the newest one is awaited, and only until it is answered or
/// the picker opens again, so a reply the daemon was slow with cannot close a
/// newer opening and paste into whatever is behind it. Pure, so the rule is
/// tested without a daemon or a display.
struct PickerChoice: Equatable {
    /// The newest choice's id. Ids are never reused.
    private(set) var latest = 0
    private(set) var isAwaited = false

    /// A new choice, which supersedes any before it.
    func choosing() -> PickerChoice {
        PickerChoice(latest: latest + 1, isAwaited: true)
    }

    /// Nothing chosen so far is awaited: the awaited reply has been taken, or
    /// the picker opened again.
    func settled() -> PickerChoice {
        PickerChoice(latest: latest, isAwaited: false)
    }

    /// Whether the reply to choice `id` may close the picker and paste, which
    /// takes a picker that is still `isVisible`.
    func completes(_ id: Int, isVisible: Bool) -> Bool {
        isVisible && isAwaited && id == latest
    }
}
