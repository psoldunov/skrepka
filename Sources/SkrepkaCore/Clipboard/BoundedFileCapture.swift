import Foundation

#if canImport(os)
    import os
#else
    import Logging
#endif

/// Keeps blocking file work out of the serial clipboard consumer. Only one
/// file selection can be in flight, with no pending selections retained.
@MainActor
public final class BoundedFileCapture {
    private var fileTask: Task<Void, Never>?
    private var latestCopy: UUID?

    /// Creates an idle intake for a clipboard consumer.
    public init() {}

    /// Records a watcher decision using the supplied store and sync callbacks.
    ///
    /// Text and images finish inline. A file selection gets up to `fileLimit`
    /// bytes bundled and returns its task immediately if the file slot is free.
    /// The unrecorded callback receives the hash when known. Only the newest
    /// copy's completion may affect live sync.
    @discardableResult
    public func process(
        _ decision: CaptureDecision,
        fileLimit: Int,
        capture: @escaping @MainActor (ClipItem) async -> Bool,
        offer: @escaping @MainActor (ClipItem) -> Void,
        unrecorded: @escaping @MainActor (String?) -> Void
    ) async -> Task<Void, Never>? {
        guard let item = decision.item else {
            latestCopy = nil
            if decision.isRefusedCopy { unrecorded(nil) }
            return nil
        }

        let copy = UUID()
        latestCopy = copy
        let record: @MainActor (ClipItem) async -> Void = { [weak self] item in
            guard !Task.isCancelled else { return }
            let recorded = await capture(item)
            guard !Task.isCancelled, self?.latestCopy == copy else { return }
            if recorded {
                offer(item)
            } else {
                unrecorded(item.contentHash)
            }
        }

        guard item.kind.isFileSystemEntry else {
            await record(item)
            return nil
        }
        guard fileTask == nil else {
            SkrepkaLog.clipboard.notice("Skipped a file copy while another file copy was still being read.")
            unrecorded(item.contentHash)
            return nil
        }

        let task = Task { [weak self] in
            defer { self?.fileTask = nil }
            guard !Task.isCancelled else { return }
            await record(FileBundleReader.attachingBundle(to: item, limit: fileLimit))
        }
        fileTask = task
        return task
    }

    /// Invalidates pending sync callbacks and cancels file work. The slot stays
    /// occupied until the current operation returns from any blocking I/O.
    public func stop() {
        latestCopy = nil
        fileTask?.cancel()
    }
}
