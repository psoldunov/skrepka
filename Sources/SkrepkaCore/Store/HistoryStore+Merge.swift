// The receiving half of the sync surface, split from HistoryStore+Sync.swift to keep both under 300 lines.
#if canImport(SwiftData)

    import Foundation
    import SkrepkaSync
    import SwiftData
    import os

    /// What a plan changed about the list, gathered as it is applied.
    ///
    /// The plan is the delta, so there is no reason to rediscover it by rebuilding
    /// the projection afterwards — see ``HistoryStore/project(upserts:removals:)``.
    /// Written rather than removed wins when an action touches a row twice, which
    /// is why a written row is dropped from `removals`: the merge can delete
    /// content and then learn it again in the same plan.
    struct MergeDelta {
        private(set) var written: [ClipSummary] = []
        private(set) var removals: Set<UUID> = []

        mutating func write(_ row: ClipSummary) {
            written.append(row)
            removals.remove(row.id)
        }

        mutating func remove(_ id: UUID) {
            written.removeAll { $0.id == id }
            removals.insert(id)
        }
    }

    extension HistoryStore {
        /// Plans and applies the peer's items and tombstones at `receivedAt` without leaving store isolation.
        /// - Parameters:
        ///   - items: The peer's offered rows.
        ///   - tombstones: The peer's deletions.
        ///   - receivedAt: The merge and retention clock.
        /// - Returns: The pre-merge index and retained actions for payload fetch planning.
        @discardableResult
        public func mergeRemote(
            items: [SyncClipMeta], tombstones: [Tombstone], receivedAt: Date
        ) throws -> (localItems: [SyncClipMeta], actions: [MergeAction]) {
            let localItems = try syncIndex(since: nil)
            let raw = MergeEngine.plan(
                MergeInput(
                    localItems: localItems,
                    localTombstones: try self.tombstones(since: nil),
                    remoteItems: items,
                    remoteTombstones: tombstones,
                    now: receivedAt
                )
            )
            guard !raw.isEmpty else { return (localItems, []) }
            let plan = try retentionPlan(raw, now: receivedAt)
            try applyHistoryPlan(plan)
            return (localItems, plan)
        }

        /// Applies the actions with one pair of lookups and one save per chunk,
        /// then updates the list projection with the applied delta.
        /// `HistoryStoring.discardRelay` uses this path to delete relays by hash.
        /// - Parameter actions: The proposed history writes.
        public func applyRemote(_ actions: [MergeAction]) throws {
            guard !actions.isEmpty else { return }
            try applyHistoryPlan(retentionPlan(actions, now: Date()))
        }

        /// Commits an already constrained plan.
        ///
        /// Prunes expired tombstones here because a store that only receives
        /// never takes the deletion paths that would otherwise prune them.
        /// Rolls back a failed chunk because `mainContext` autosaves: staged
        /// inserts would otherwise be committed on the next runloop turn.
        ///
        /// The chunks saved before it stay saved, so the list takes those before
        /// it is reloaded: a reload that cannot read the store keeps the list, and
        /// no later sync would find a difference left to publish.
        /// - Parameter actions: The retained writes to apply.
        private func applyHistoryPlan(_ actions: [MergeAction]) throws {
            guard !actions.isEmpty else { return }
            pruneExpiredTombstones()

            var delta = MergeDelta()
            var saved = delta
            do {
                for batch in actions.batches(of: Self.syncBatchSize) {
                    try stage(batch, into: &delta)
                    try context.save()
                    saved = delta
                }
            } catch {
                context.rollback()
                project(upserts: saved.written, removals: saved.removals)
                reload()
                throw error
            }

            SkrepkaLog.noteConcealedOffers(in: actions)
            project(upserts: delta.written, removals: delta.removals)
        }

        /// Writes what one batch of actions comes to, without saving.
        ///
        /// Two queries for the whole batch. One per action is what made a
        /// 500-action plan against a 5,000-item store take 304 ms rather than 172:
        /// the cost is the round trips rather than the work inside them.
        ///
        /// `#Index` on `contentHash` was tried and dropped: it moved neither number
        /// at 500 or 5,000 rows, and an index is a schema change whose migration
        /// behaviour OQ-9 did not test. Worth revisiting only if a store ever grows
        /// well past its retention cap.
        func stage(_ actions: ArraySlice<MergeAction>, into delta: inout MergeDelta) throws {
            var records = try clipRecords(matching: actions.compactMap(\.clipHash))
            var tombstones = try tombstoneRecords(matching: actions.compactMap(\.tombstoneHash))
            var clips = records.mapValues(ClipRecordMapping.clip(from:))
            let writes = HistoryRules.writes(
                for: actions,
                clips: clips,
                tombstones: tombstones.compactMapValues(TombstoneRecordMapping.tombstone(from:)),
                localDeviceID: localDeviceID,
                now: Date()
            )
            for write in writes {
                switch write {
                case .insert(let meta):
                    let clip = ClipState(meta)
                    let record = try ClipRecordMapping.makeRecord(from: meta, clip: clip)
                    context.insert(record)
                    records[meta.contentHash] = record
                    clips[meta.contentHash] = clip
                    delta.write(ClipRecordMapping.summary(from: record, clip: clip))
                case .update(let contentHash, let clip):
                    guard let record = records[contentHash],
                        let held = clips.updateValue(clip, forKey: contentHash)
                    else { continue }
                    ClipRecordMapping.write(clip, over: held, to: record)
                    delta.write(ClipRecordMapping.summary(from: record, clip: clip))
                case .delete(let contentHash):
                    guard let record = records.removeValue(forKey: contentHash) else { continue }
                    delta.remove(record.id)
                    context.delete(record)
                case .recordTombstone(let tombstone):
                    replace(&tombstones[tombstone.contentHash], with: tombstone)
                case .dropTombstone(let contentHash):
                    tombstones.removeValue(forKey: contentHash).map(context.delete)
                }
            }
        }

        /// Stores a tombstone in the row held for its content, or in a new one.
        private func replace(_ held: inout TombstoneRecord?, with tombstone: Tombstone) {
            guard let held else {
                let record = TombstoneRecordMapping.makeRecord(from: tombstone)
                context.insert(record)
                held = record
                return
            }
            held.deletedAt = tombstone.deletedAt
            held.deviceIDHex = tombstone.deviceID.hex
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
