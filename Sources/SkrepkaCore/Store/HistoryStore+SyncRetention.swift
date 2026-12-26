#if canImport(SwiftData)
    import Foundation
    import SkrepkaSync
    import SwiftData

    extension HistoryStore {
        /// Constrains merge actions to the current local retention limits.
        /// - Parameters:
        ///   - actions: The proposed history writes.
        ///   - now: The retention clock.
        /// - Returns: Writes that retain only rows worth keeping locally.
        func retentionPlan(_ actions: [MergeAction], now: Date) throws -> [MergeAction] {
            guard retention.maximumItems != nil || retention.maximumAge != nil else { return actions }
            return HistoryRules.retaining(
                actions,
                clips: try retentionClips(),
                tombstones: Dictionary(
                    try tombstones(since: nil).map { ($0.contentHash, $0) },
                    uniquingKeysWith: { first, _ in first }),
                maximumItems: retention.maximumItems,
                maximumAge: retention.maximumAge,
                now: now)
        }

        /// Reads all local row states, including rows concealed from sync.
        /// - Returns: Rows by content identity.
        private func retentionClips() throws -> [String: ClipState] {
            Dictionary(
                try context.fetch(FetchDescriptor<ClipRecord>()).map {
                    ($0.contentHash, ClipRecordMapping.clip(from: $0))
                }, uniquingKeysWith: { first, _ in first })
        }
    }
#endif
