#if os(Linux)

    import Foundation
    import SkrepkaSync

    /// `SQLiteHistoryStore` as a sync peer sees it.
    ///
    /// Empty because every requirement is already public API of the store: an
    /// actor-isolated synchronous method witnesses an `async` requirement, so the
    /// hop happens at the call site and nothing here needs a forwarding shim.
    extension SQLiteHistoryStore: HistoryStoring {}

#endif
