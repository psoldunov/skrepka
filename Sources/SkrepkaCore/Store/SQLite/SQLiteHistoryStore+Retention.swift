// Retention as something the daemon changes while it runs, split from
// SQLiteHistoryStore.swift. Fenced to Linux with the rest of this directory
// (D-3).
#if os(Linux)

    import Foundation

    extension SQLiteHistoryStore {
        /// The policy eviction runs against now.
        public var retentionPolicy: RetentionPolicy { retention }

        /// Replaces the retention policy and applies it at once.
        ///
        /// At once rather than at the next copy: a user who lowers the cap from
        /// 5000 to 100 expects the history to hold 100 entries when the window
        /// closes, not on some later copy they may never make. Evicts exactly as
        /// capture does — no tombstones, see ``sweepRetention(now:)`` — so a
        /// lower cap here never reaches into a peer's history.
        ///
        /// - Returns: how many entries the new policy evicted.
        @discardableResult
        public func setRetention(_ policy: RetentionPolicy, now: Date = Date()) throws -> Int {
            retention = policy
            return try sweepRetention(now: now)
        }

        /// Evicts entries past the retention limits.
        ///
        /// Runs after every local copy and on
        /// ``RetentionPolicy/keepSweeping(_:)``'s schedule.
        ///
        /// **This writes no tombstones, and that is the point.** Eviction is not
        /// deletion: absence means "evicted here", and a tombstone would make a
        /// 500-item cap on this machine wipe a peer configured to keep 5000.
        /// Anything that starts writing tombstones from here is a bug.
        ///
        /// - Parameter now: The clock used to evaluate the age limit.
        /// - Returns: how many entries it evicted.
        @discardableResult
        public func sweepRetention(now: Date = Date()) throws -> Int {
            guard retention.maximumItems != nil || retention.maximumAge != nil else { return 0 }
            let doomed = retention.idsToEvict(from: try summaries(), now: now)
            guard !doomed.isEmpty else { return 0 }
            try database.transaction {
                for id in doomed {
                    try database.run("DELETE FROM clip WHERE id = ?", [.value(id)])
                }
            }
            sweepFileCache()
            return doomed.count
        }

        /// What the history holds, for the Settings window's figures.
        ///
        /// Pictures are counted by ``ClipSummary/isPicture``, the same rule the
        /// macOS History pane counts by.
        public func counts() throws -> HistoryCounts {
            let all = try summaries()
            return HistoryCounts(
                entries: all.count,
                pinned: all.count(where: \.isPinned),
                pictures: all.count(where: \.isPicture)
            )
        }

        /// How many entries, pinned entries and pictures the history holds.
        public struct HistoryCounts: Sendable, Hashable {
            public let entries: Int
            public let pinned: Int
            public let pictures: Int
        }
    }

#endif
