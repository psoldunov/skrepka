// SwiftData only; the Linux daemon names entries by content hash throughout.
#if canImport(SwiftData)

    import Foundation
    import os

    extension HistoryStore {
        /// The persisted version to announce, or nil if either copy is concealed or the row is gone.
        public func livePushCreatedAt(for item: ClipItem) -> Date? {
            guard !item.isConcealed else { return nil }
            do {
                guard let row = try recordMatching(contentHash: item.contentHash), !row.isConcealed else {
                    return nil
                }
                return row.createdAt
            } catch {
                SkrepkaLog.store.error(
                    "Failed to check whether a clip can be pushed: \(error.localizedDescription)")
                return nil
            }
        }

        /// The entry a content hash names, or nil when there is none.
        ///
        /// For a transfer, which knows its item only by the hash it has on
        /// both machines, to find the row the picker draws it on.
        public func entryID(forContentHash contentHash: String) -> UUID? {
            do {
                return try recordMatching(contentHash: contentHash)?.id
            } catch {
                SkrepkaLog.store.error(
                    "Failed to find an entry by content hash: \(error.localizedDescription)")
                return nil
            }
        }
    }

#endif
