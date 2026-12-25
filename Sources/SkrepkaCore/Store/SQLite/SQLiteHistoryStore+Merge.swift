// The receiving half of the Linux store's sync surface. Raw SQLite is the Linux
// engine (D-3) and macOS never resolves the CSQLite target, so this is fenced to
// Linux.
#if os(Linux)

    import Foundation
    import Logging
    import SkrepkaSync

    extension SQLiteHistoryStore {
        /// How many actions share one pair of lookups. Bounds the parameters of
        /// one `IN` list, which SQLite caps.
        private static let lookupBatchSize = 500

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

        /// Applies a merge plan. **One transaction for the whole plan.**
        ///
        /// The SwiftData store commits per chunk of 100 because that is what bounds
        /// the dirty set SwiftData carries and the work one `save()` has to do.
        /// SQLite has no such pressure, and a single transaction is both faster and
        /// a stronger guarantee: a failure leaves the store exactly as the plan
        /// found it.
        public func applyRemote(_ actions: [MergeAction]) throws {
            guard !actions.isEmpty else { return }

            // Before the plan, and outside its transaction: a store that only ever
            // receives would otherwise never prune, because the deletion paths that
            // do it are the ones it never takes. `MergeEngine` drops expired records
            // before it plans, so nothing in `actions` is a record this could
            // contradict.
            pruneExpiredTombstones()
            try database.transaction { try write(actions) }
            // A peer's tombstone removes rows too, and their files with them.
            sweepFileCache()
            SkrepkaLog.noteConcealedOffers(in: actions)
        }

        /// Writes what the actions come to. Caller owns the transaction.
        func write(_ actions: [MergeAction]) throws {
            for batch in actions.batches(of: Self.lookupBatchSize) {
                let rows = try clipRows(matching: batch.compactMap(\.clipHash))
                var ids = rows.mapValues(\.id)
                let writes = HistoryRules.writes(
                    for: batch,
                    clips: rows.mapValues(\.clip),
                    tombstones: try tombstones(matching: batch.compactMap(\.tombstoneHash)),
                    localDeviceID: localDeviceID,
                    now: Date()
                )
                for write in writes { try perform(write, ids: &ids) }
            }
        }

        /// - Parameter ids: the rows the plan was made for, by content hash.
        private func perform(_ write: HistoryWrite, ids: inout [String: UUID]) throws {
            switch write {
            case .insert(let meta):
                ids[meta.contentHash] = try insertLearned(meta, clip: ClipState(meta))
            case .update(let contentHash, let clip):
                if let id = ids[contentHash] { try update(id, to: clip) }
            case .delete(let contentHash):
                // The payload goes with it: `clip_representation` cascades.
                try database.run("DELETE FROM clip WHERE content_hash = ?", [.value(contentHash)])
            case .recordTombstone(let tombstone):
                try replaceTombstone(tombstone)
            case .dropTombstone(let contentHash):
                try database.run("DELETE FROM tombstone WHERE content_hash = ?", [.value(contentHash)])
            }
        }

        // MARK: - Offers with bytes

        /// Records an item learned from a peer, with whatever payload bytes came
        /// with it.
        ///
        /// Metadata is eager and payload is lazy (design §7), so ``applyRemote(_:)``
        /// writes a row with no bytes and they arrive here later, on a fetch the
        /// transport decided to make.
        ///
        /// Writes no tombstone and applies no retention, the same division
        /// ``applyRemote(_:)`` keeps: eviction is a local policy decision and does
        /// not belong on the path that learns something.
        ///
        /// - Returns: true if the offer was accepted, including when its bytes were already held.
        @discardableResult
        public func capture(_ meta: SyncClipMeta, payloads: [RepresentationKey: Data]) throws -> Bool {
            SkrepkaLog.noteConcealedOffers(in: [.insert(meta)])
            return try database.transaction {
                let row = try clipRow(contentHash: meta.contentHash)
                let deletion = try tombstone(for: meta.contentHash)
                guard HistoryRules.admits(meta, onto: row?.clip, deletion: deletion, now: Date()) else {
                    return false
                }
                let arrived = ForeignFileGuard.missing(
                    from: payloads,
                    in: row?.clip,
                    holding: try row.map { try heldRepresentationTypes(clipID: $0.id) } ?? [],
                    localDeviceID: localDeviceID
                )
                let clip = HistoryRules.received(
                    meta, onto: row?.clip, picture: ImageFileProbe.arrivedPicture(in: arrived))
                if let row, row.clip != clip { try update(row.id, to: clip) }
                try fill(arrived, clipID: try row?.id ?? insertLearned(meta, clip: clip))
                return true
            }
        }

        /// Adds a row for content this store did not have, with the sizes the
        /// peer claims and no bytes. A row listing nothing would never be
        /// fetched.
        private func insertLearned(_ meta: SyncClipMeta, clip: ClipState) throws -> UUID {
            let row = SQLiteClipRow(contentHash: meta.contentHash, clip: clip)
            try insert(row, representations: SQLiteRepresentationMapping.rows(from: meta))
            return row.id
        }

        /// Writes bytes the row lacks, whether or not it was learned with an
        /// entry for them.
        private func fill(_ representations: [String: Data], clipID: UUID) throws {
            guard !representations.isEmpty else { return }
            let statement = try database.prepare(
                """
                INSERT INTO clip_representation (clip_id, "type", byte_count, bytes) VALUES (?, ?, ?, ?)
                ON CONFLICT (clip_id, "type") DO UPDATE SET bytes = excluded.bytes, byte_count = excluded.byte_count
                """
            )
            for row in SQLiteRepresentationMapping.rows(from: ClipPayload(representations: representations)) {
                try statement.bind(row.bindings(clipID: clipID))
                try statement.run()
            }
        }
    }

#endif
