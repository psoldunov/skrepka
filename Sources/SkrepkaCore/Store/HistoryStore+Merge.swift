// The receiving half of the sync surface, split from HistoryStore+Sync.swift to
// keep both files under the 300-line ceiling. Linux gets a separate SQLite
// conformance of HistoryStoring in Phase 4 storage work (D-9).
#if canImport(SwiftData)

    import Foundation
    import SkrepkaSync
    import SwiftData
    import os

    /// Every row one chunk of a plan will touch, fetched in two queries instead of
    /// one per action.
    ///
    /// Mutable because the chunk edits it as it goes: an insert has to be visible
    /// to a later action in the same chunk, and a delete has to stop being visible.
    /// SwiftData's own fetches include pending changes, so this only has to
    /// reproduce what a re-fetch would have said.
    private struct MergeLookups {
        var clips: [String: ClipRecord]
        var tombstones: [String: TombstoneRecord]
    }

    /// What a plan changed about the list, gathered as it is applied.
    ///
    /// The plan is the delta, so there is no reason to rediscover it by rebuilding
    /// the projection afterwards — see ``HistoryStore/project(upserts:removals:)``.
    /// Written rather than removed wins when an action touches a row twice, which
    /// is why a written row is dropped from `removals`: the merge can delete
    /// content and then learn it again in the same plan.
    private struct MergeDelta {
        private(set) var written: [ClipRecord] = []
        private(set) var removals: Set<UUID> = []

        mutating func write(_ record: ClipRecord) {
            written.append(record)
            removals.remove(record.id)
        }

        mutating func remove(_ id: UUID) {
            written.removeAll { $0.id == id }
            removals.insert(id)
        }
    }

    extension HistoryStore {
        /// Plans and applies the peer's items and tombstones at `receivedAt` without leaving store isolation.
        /// Returns the pre-merge index and the actions for payload fetch planning.
        @discardableResult
        public func mergeRemote(
            items: [SyncClipMeta], tombstones: [Tombstone], receivedAt: Date
        ) throws -> (localItems: [SyncClipMeta], actions: [MergeAction]) {
            let localItems = try syncIndex(since: nil)
            let plan = MergeEngine.plan(
                MergeInput(
                    localItems: localItems,
                    localTombstones: try self.tombstones(since: nil),
                    remoteItems: items,
                    remoteTombstones: tombstones,
                    now: receivedAt
                )
            )
            try applyRemote(plan)
            return (localItems, plan)
        }

        /// Applies the actions with one pair of lookups and one save per chunk,
        /// then updates the list projection with the applied delta.
        public func applyRemote(_ actions: [MergeAction]) throws {
            guard !actions.isEmpty else { return }

            // Before the plan, not after: a store that only ever receives would
            // otherwise never prune, because the deletion paths that do it are the
            // ones it never takes. `MergeEngine` drops expired records before it
            // plans, so nothing in `actions` is a record this could contradict.
            pruneExpiredTombstones()

            var rejectedConcealed = 0
            var delta = MergeDelta()
            do {
                for start in stride(from: 0, to: actions.count, by: Self.syncBatchSize) {
                    let chunk = actions[start..<min(start + Self.syncBatchSize, actions.count)]
                    var lookups = try self.lookups(for: chunk)
                    for action in chunk {
                        try apply(
                            action,
                            into: &lookups,
                            delta: &delta,
                            rejectedConcealed: &rejectedConcealed
                        )
                    }
                    try context.save()
                }
            } catch {
                // A half-applied chunk is not merely lost work: `mainContext` has
                // `autosaveEnabled` on, so the inserts already staged would be
                // committed on the next runloop turn without anything having
                // decided to commit them. Discarding them leaves the store on a
                // chunk boundary, which the next plan can re-derive — a merge is
                // idempotent, so re-running it costs nothing.
                context.rollback()
                reload()
                throw error
            }

            if rejectedConcealed > 0 {
                SkrepkaLog.store.error(
                    "Refused \(rejectedConcealed) concealed items offered by a peer; concealed content does not sync."
                )
            }
            project(upserts: delta.written, removals: delta.removals)
        }

        private func apply(
            _ action: MergeAction,
            into lookups: inout MergeLookups,
            delta: inout MergeDelta,
            rejectedConcealed: inout Int
        ) throws {
            switch action {
            case .insert(let meta):
                try insert(
                    meta,
                    into: &lookups,
                    delta: &delta,
                    rejectedConcealed: &rejectedConcealed
                )
            case .bumpCreatedAt(let contentHash, let date):
                bumpCreatedAt(contentHash: contentHash, to: date, in: lookups, delta: &delta)
            case .applyPin(let contentHash, let register):
                applyPin(contentHash: contentHash, register: register, in: lookups, delta: &delta)
            case .deleteLocally(let contentHash):
                deleteLocally(contentHash: contentHash, in: &lookups, delta: &delta)
            case .recordTombstone(let tombstone):
                upsertTombstone(tombstone, into: &lookups.tombstones)
            case .dropTombstone(let contentHash):
                dropTombstone(contentHash: contentHash, from: &lookups.tombstones)
            }
        }

        // MARK: - Actions

        /// Inserts visible peer metadata unless the hash is already held or covered by a live deletion.
        private func insert(
            _ meta: SyncClipMeta,
            into lookups: inout MergeLookups,
            delta: inout MergeDelta,
            rejectedConcealed: inout Int
        ) throws {
            guard !meta.isConcealed else {
                rejectedConcealed += 1
                return
            }
            guard lookups.clips[meta.contentHash] == nil else { return }
            let deletedAt = lookups.tombstones[meta.contentHash]?.deletedAt
            guard !TombstoneExpiry.covers(createdAt: meta.createdAt, deletedAt: deletedAt, at: Date()) else {
                return
            }
            let record = try SyncMetaMapping.makeRecord(from: meta)
            context.insert(record)
            lookups.clips[meta.contentHash] = record
            delta.write(record)
        }

        /// A repeat copy on a peer moved the item up.
        ///
        /// Guarded by `<` rather than `!=`: `createdAt` merges by max, so a plan
        /// applied twice, or two plans arriving out of order, cannot move a row
        /// backwards.
        private func bumpCreatedAt(
            contentHash: String,
            to date: Date,
            in lookups: MergeLookups,
            delta: inout MergeDelta
        ) {
            guard let record = lookups.clips[contentHash], record.createdAt < date else { return }
            record.createdAt = date
            delta.write(record)
        }

        /// Adopts the merged pin register wholesale — value, timestamp and author.
        ///
        /// Writing only `isPinned` would leave the local register stamped with the
        /// old time and device, so the next merge would compute the same action
        /// again and the pin would never converge.
        private func applyPin(
            contentHash: String,
            register: LWWRegister<Bool>,
            in lookups: MergeLookups,
            delta: inout MergeDelta
        ) {
            guard let record = lookups.clips[contentHash] else { return }
            if record.pinnedAt != nil {
                let held = SyncMetaMapping.pinRegister(
                    from: record, localDeviceID: localDeviceID ?? register.deviceID
                )
                guard held.merged(with: register) == register else { return }
            }
            record.isPinned = register.value
            record.pinnedAt = register.timestamp
            record.pinnedBy = register.deviceID.hex
            delta.write(record)
        }

        /// Removes content a live tombstone covers.
        ///
        /// Writes no tombstone of its own. The plan carries `.recordTombstone`
        /// separately when one is needed, and writing a second one here would
        /// restamp somebody else's deletion with this device's clock and identity.
        private func deleteLocally(
            contentHash: String,
            in lookups: inout MergeLookups,
            delta: inout MergeDelta
        ) {
            guard let record = lookups.clips[contentHash] else { return }
            if let deletedAt = lookups.tombstones[contentHash]?.deletedAt {
                guard TombstoneExpiry.covers(createdAt: record.createdAt, deletedAt: deletedAt, at: Date())
                else { return }
            }
            lookups.clips.removeValue(forKey: contentHash)
            let id = record.id
            context.delete(record)
            delta.remove(id)
        }

        /// Removes the currently held tombstone for the hash if its retention window has passed.
        private func dropTombstone(
            contentHash: String,
            from held: inout [String: TombstoneRecord]
        ) {
            guard let record = held[contentHash],
                TombstoneExpiry.isExpired(deletedAt: record.deletedAt, at: Date())
            else { return }
            held.removeValue(forKey: contentHash)
            context.delete(record)
        }

        // MARK: - Lookups

        /// Two queries for a whole chunk.
        ///
        /// The alternative — `recordMatching(contentHash:)` per action — is what
        /// made a 500-action plan against a 5,000-item store take 304 ms rather
        /// than 172: 500 SQLite round trips, and the cost is the round trips rather
        /// than the work inside them.
        ///
        /// `#Index` on `contentHash` was tried and dropped: it moved neither number
        /// at 500 or 5,000 rows, and an index is a schema change whose migration
        /// behaviour OQ-9 did not test. Worth revisiting only if a store ever grows
        /// well past its retention cap.
        private func lookups(for chunk: ArraySlice<MergeAction>) throws -> MergeLookups {
            var clipHashes: [String] = []
            var tombstoneHashes: [String] = []
            for action in chunk {
                switch action {
                case .insert(let meta):
                    clipHashes.append(meta.contentHash)
                    tombstoneHashes.append(meta.contentHash)
                case .bumpCreatedAt(let contentHash, _), .applyPin(let contentHash, _):
                    clipHashes.append(contentHash)
                case .deleteLocally(let contentHash):
                    clipHashes.append(contentHash)
                    tombstoneHashes.append(contentHash)
                case .recordTombstone(let tombstone):
                    tombstoneHashes.append(tombstone.contentHash)
                case .dropTombstone(let contentHash):
                    tombstoneHashes.append(contentHash)
                }
            }
            return MergeLookups(
                clips: try clipRecords(matching: clipHashes),
                tombstones: try tombstoneRecords(matching: tombstoneHashes)
            )
        }

        private func clipRecords(matching contentHashes: [String]) throws -> [String: ClipRecord] {
            guard !contentHashes.isEmpty else { return [:] }
            let wanted = contentHashes
            let records = try context.fetch(
                FetchDescriptor<ClipRecord>(predicate: #Predicate { wanted.contains($0.contentHash) })
            )
            // `uniquingKeysWith` rather than a subscript loop so a store that
            // somehow holds two rows for one hash keeps one instead of trapping.
            return Dictionary(records.map { ($0.contentHash, $0) }) { first, _ in first }
        }
    }

#endif
