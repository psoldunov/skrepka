#if canImport(SwiftData)

    import Foundation
    import SkrepkaSync
    import SwiftData
    import os

    // MARK: - Offering

    extension HistoryStore {
        /// How many rows are looked up, applied and saved at a time.
        ///
        /// Bounds three things at once: the dirty set SwiftData carries in one
        /// transaction, the `IN` list each batched lookup builds, and how much work
        /// a single `save()` has to do. Chosen for the last of those — a plan is
        /// metadata, so the batch can be generous without holding much memory.
        static var syncBatchSize: Int { 100 }

        /// Metadata for every syncable item, oldest first.
        ///
        /// Never includes concealed content. **The filter lives here and nowhere
        /// else**: `SkrepkaSync` never sees a payload it was not handed, so the
        /// storage boundary is the only place that can honestly enforce the rule.
        /// It is unconditional — D-7 settled that concealed items do not cross the
        /// wire in v1 and that there is no preference to change that, which is why
        /// this takes no parameter for it.
        ///
        /// **Only representations this device holds bytes for are described**, per
        /// `SyncClipMeta`: a list is a claim about what its owner can serve, so a
        /// row learned from a peer and never fetched is offered promising nothing.
        ///
        /// - Parameter cursor: return only items created strictly after this
        ///   instant. `nil` offers everything. Ordered ascending, so the last
        ///   element's `createdAt` is the caller's next cursor.
        public func syncIndex(since cursor: Date?) throws -> [SyncClipMeta] {
            guard let localDeviceID else { throw HistoryStoreSyncError.deviceIdentityUnavailable }

            var backfilled = 0
            let records = try syncableRecords(since: cursor)
            var metas: [SyncClipMeta] = []
            metas.reserveCapacity(records.count)
            for record in records {
                let representations = servableIndex(of: record, backfilled: &backfilled)
                metas.append(
                    ClipRecordMapping.clip(from: record).meta(
                        contentHash: record.contentHash,
                        representations: RepresentationKeyMap.descriptors(from: representations),
                        localDeviceID: localDeviceID
                    )
                )
            }
            saveBackfill(count: backfilled)
            return metas
        }

        private func syncableRecords(since cursor: Date?) throws -> [ClipRecord] {
            try context.fetch(
                FetchDescriptor<ClipRecord>(
                    predicate: Self.syncablePredicate(since: cursor),
                    sortBy: [SortDescriptor(\.createdAt, order: .forward)]
                )
            )
        }

        /// Written as two `return`s rather than one `if` expression: `#Predicate`
        /// expands to a value pack, which the compiler refuses as an if-expression
        /// branch ("value pack expansion can only appear inside a function argument
        /// list"). Not a style choice.
        private static func syncablePredicate(since cursor: Date?) -> Predicate<ClipRecord> {
            guard let cursor else { return #Predicate { !$0.isConcealed } }
            return #Predicate { !$0.isConcealed && $0.createdAt > cursor }
        }

        /// Reads the held index, backfilling legacy rows from their payload once.
        private func servableIndex(of record: ClipRecord, backfilled: inout Int) -> [String: Int] {
            do {
                if let held = record.heldRepresentationIndex { return try RepresentationIndex.decode(held) }
                let index = RepresentationIndex.make(
                    from: try ClipRecordMapping.decodePayload(record.payloadData))
                let encoded = try RepresentationIndex.encode(index)
                record.heldRepresentationIndex = encoded
                if record.representationIndex == nil { record.representationIndex = encoded }
                backfilled += 1
                return index
            } catch {
                SkrepkaLog.store.error(
                    "Failed to read the representation index of an entry: \(error.localizedDescription)"
                )
                return [:]
            }
        }

        /// Persists whatever ``servableIndex(of:backfilled:)`` backfilled.
        ///
        /// A failure here is not a failure of the index: the metadata already
        /// returned is correct, and the only cost is recomputing it next time. So
        /// it is logged rather than thrown, which would fail a sync over a cache
        /// write.
        /// - Parameter count: How many rows were backfilled; 0 saves nothing.
        private func saveBackfill(count: Int) {
            guard count > 0 else { return }
            do {
                try saveOrRollBack()
            } catch {
                SkrepkaLog.store.error(
                    "Failed to store backfilled representation indexes: \(error.localizedDescription)"
                )
            }
        }
    }

    // MARK: - Saving

    extension HistoryStore {
        /// Saves what is staged, or discards all of it.
        ///
        /// `mainContext` autosaves and its fetches see staged changes, so a
        /// refused change left there could still take effect after its caller
        /// reported a failure. For a write with no change to the list: one that
        /// has some publishes it, or reloads, itself.
        /// - Throws: The error of the save, after the rollback.
        func saveOrRollBack() throws {
            do {
                try context.save()
            } catch {
                context.rollback()
                throw error
            }
        }
    }

    // MARK: - Tombstones

    extension HistoryStore {
        /// Deletions this store has recorded, newest first.
        ///
        /// Expired records are returned too. `MergeEngine` applies
        /// `SyncLimits.tombstoneRetention` against its own `now`, and filtering here
        /// as well would put the expiry rule in two places that can disagree.
        ///
        /// Concealed content is not in here, and is not filtered out on the way
        /// out either: ``recordDeletions(of:)`` writes no tombstone for it in the
        /// first place, which is the only point at which the row is still there to
        /// be consulted.
        ///
        /// - Parameter since: return only deletions recorded strictly after this
        ///   instant. `nil` returns all of them.
        public func tombstones(since: Date?) throws -> [Tombstone] {
            let descriptor = FetchDescriptor<TombstoneRecord>(
                predicate: since.map { cursor in #Predicate { $0.deletedAt > cursor } },
                sortBy: [SortDescriptor(\.deletedAt, order: .reverse)]
            )
            var result: [Tombstone] = []
            for record in try context.fetch(descriptor) {
                guard let tombstone = TombstoneRecordMapping.tombstone(from: record) else {
                    SkrepkaLog.store.error(
                        "Skipping a tombstone whose device identifier is not a 64-character hex string."
                    )
                    continue
                }
                result.append(tombstone)
            }
            return result
        }

        /// Records a deletion, folding it into one this store already holds.
        /// - Parameter tombstone: The deletion to record.
        /// - Throws: When the store refuses, in which case nothing is recorded.
        public func recordTombstone(_ tombstone: Tombstone) throws {
            var delta = MergeDelta()
            try stage([.recordTombstone(tombstone)], into: &delta)
            try saveOrRollBack()
        }

        /// Writes the tombstones ``HistoryRules/tombstone(deleting:createdAt:isConcealed:by:now:)``
        /// owes for rows this device just deleted.
        ///
        /// The caller takes the deletion values from the rows before removing them
        /// and saves both changes together. Without a local identity there is no
        /// tombstone to write.
        func recordDeletions(
            of deletions: [(contentHash: String, isConcealed: Bool, createdAt: Date)]
        ) throws {
            guard let localDeviceID else { return }
            let now = Date()
            let tombstones = deletions.compactMap { deletion in
                HistoryRules.tombstone(
                    deleting: deletion.contentHash,
                    createdAt: deletion.createdAt,
                    isConcealed: deletion.isConcealed,
                    by: localDeviceID,
                    now: now
                )
            }
            var delta = MergeDelta()
            for batch in tombstones.map(MergeAction.recordTombstone).batches(of: Self.syncBatchSize) {
                try stage(batch, into: &delta)
            }
        }

        /// Deletes tombstones `MergeEngine` would no longer honour.
        ///
        /// One row accumulates per deletion and nothing else revisits the table, so
        /// without this the store grows forever and ``tombstones(since:)`` walks
        /// every row it ever wrote.
        ///
        /// **Runs on the deletion paths, never on capture.** `sweepRetention()` is
        /// the precedent for housekeeping-on-write, and it is the one method here
        /// that must write no tombstone at all; putting the pruning of tombstones
        /// beside it would leave two kinds of tombstone housekeeping one line apart
        /// with opposite rules. Deletion is where these rows come from, so deletion
        /// is where they are cleared.
        ///
        /// The fetch is a narrowing hint, not the rule: see
        /// `Tombstone.expiryCutoff(at:)`. Ordinarily it selects nothing, which is
        /// what keeps this cheap enough to run on every deletion.
        ///
        /// - Parameter now: the instant expiry is measured against, for the same
        ///   reason `MergeInput` carries one — a ninety-day window is untestable
        ///   otherwise.
        /// - Throws: When the store refuses, in which case every row stays.
        func pruneExpiredTombstones(asOf now: Date) throws {
            let cutoff = Tombstone.expiryCutoff(at: now)
            let candidates = try context.fetch(
                FetchDescriptor<TombstoneRecord>(predicate: #Predicate { $0.deletedAt <= cutoff })
            )
            var pruned = 0
            for record in candidates
            where Tombstone.isExpired(deletedAt: record.deletedAt, at: now) {
                context.delete(record)
                pruned += 1
            }
            guard pruned > 0 else { return }
            try saveOrRollBack()
        }

        /// ``pruneExpiredTombstones(asOf:)`` against the clock, logged rather than
        /// thrown.
        ///
        /// Housekeeping must not fail the deletion that triggered it: the rows the
        /// user asked to remove are gone and their tombstones are written, and a
        /// table left one generation too large is fixed by the next deletion.
        func pruneExpiredTombstones() {
            do {
                try pruneExpiredTombstones(asOf: Date())
            } catch {
                SkrepkaLog.store.error(
                    "Failed to prune expired tombstones: \(error.localizedDescription)"
                )
            }
        }

        /// The tombstone held for this content. One whose device identifier will
        /// not parse reads as absent, as it does to a merge.
        func tombstone(for contentHash: String) throws -> Tombstone? {
            try tombstoneRecords(matching: [contentHash])[contentHash]
                .flatMap(TombstoneRecordMapping.tombstone(from:))
        }

        func tombstoneRecords(matching contentHashes: [String]) throws -> [String: TombstoneRecord] {
            guard !contentHashes.isEmpty else { return [:] }
            let wanted = contentHashes
            let records = try context.fetch(
                FetchDescriptor<TombstoneRecord>(
                    predicate: #Predicate { wanted.contains($0.contentHash) }
                )
            )
            // `uniquingKeysWith` rather than a subscript loop so a store that
            // somehow holds two rows for one hash keeps one instead of trapping.
            return Dictionary(records.map { ($0.contentHash, $0) }) { first, _ in first }
        }
    }

#endif
