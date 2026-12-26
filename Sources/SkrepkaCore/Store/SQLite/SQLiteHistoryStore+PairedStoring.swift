// The Linux store's conformance to `SkrepkaSync.PairedDeviceStoring`, in a file
// of its own for the reason `+Storing.swift` is: the requirements are worth
// seeing as a checklist rather than buried at the top of the extension that
// implements them. Fenced to Linux with the rest of the SQLite engine (D-3).
#if os(Linux)

    import Foundation
    import SkrepkaSync

    /// `SQLiteHistoryStore` as the trust half of a sync stack sees it.
    ///
    /// Empty because every requirement is already public API of the store, in
    /// `SQLiteHistoryStore+Pairing.swift`: an actor-isolated synchronous method
    /// witnesses an `async` requirement, so the hop happens at the call site and
    /// nothing here needs a forwarding shim. The macOS counterpart is
    /// `Sources/Skrepka/Sync/HistoryStore+PairedDeviceStoring.swift`, which is
    /// the same one-liner for the same reason.
    extension SQLiteHistoryStore: PairedDeviceStoring {}

#endif
