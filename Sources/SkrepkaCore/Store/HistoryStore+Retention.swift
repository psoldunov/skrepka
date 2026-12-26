// Eviction, split from HistoryStore.swift so the store there stays under the
// file ceiling. Linux gets a separate SQLite conformance in `Store/SQLite/`,
// which carries the same rule in `SQLiteHistoryStore.sweepRetention()` (D-3, D-9).
#if canImport(SwiftData)

    import Foundation
    import SwiftData
    import os

    extension HistoryStore {
        /// Evicts entries past the retention limits.
        ///
        /// Runs after every local copy and on
        /// ``RetentionPolicy/keepSweeping(_:)``'s schedule.
        ///
        /// **This writes no tombstones, and that is the point.** It is one file
        /// away from ``delete(_:)`` and the difference is invisible to anyone who
        /// does not already know it matters, so: eviction is not deletion. Absence
        /// means "evicted here". Sync skips offers this device would immediately
        /// remove, without fetching their bytes. Writing a tombstone here would
        /// make a local cap remove history from peers with larger limits.
        ///
        /// Anything that starts writing tombstones from this method is a bug, not
        /// a fix.
        ///
        /// - Parameter now: The clock used to evaluate the age limit.
        /// - Returns: how many entries it evicted.
        @discardableResult
        public func sweepRetention(now: Date = Date()) -> Int {
            guard retention.maximumItems != nil || retention.maximumAge != nil else { return 0 }
            let doomed = retention.idsToEvict(from: items, now: now)
            guard !doomed.isEmpty else { return 0 }
            do {
                try context.delete(model: ClipRecord.self, where: #Predicate { doomed.contains($0.id) })
                try context.save()
                project(removals: doomed)
                return doomed.count
            } catch {
                SkrepkaLog.store.error("Failed to apply retention: \(error.localizedDescription)")
                return 0
            }
        }
    }

#endif
