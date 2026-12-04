// The receiving half of the Linux store's sync surface. Raw SQLite is the Linux
// engine (D-3) and macOS never resolves the CSQLite target, so this is fenced to
// Linux.
#if os(Linux)

    import Foundation
    import Logging
    import SkrepkaSync

    extension SQLiteHistoryStore {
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
        /// SQLite has no such pressure: a plan is metadata, the statements are
        /// prepared once, and a single transaction is both faster and a stronger
        /// guarantee — a failure leaves the store exactly as the plan found it,
        /// rather than on a chunk boundary. Re-running is free either way, because
        /// a merge is idempotent.
        ///
        /// No batched lookup either, for the same reason the SwiftData side needs
        /// one: there, 500 actions meant 500 round trips through a `ModelContext`;
        /// here every action is one statement against `clip_by_content_hash`
        /// inside an open transaction, and an insert is visible to a later action
        /// in the same plan because the database says so rather than because a
        /// dictionary was kept in step.
        public func applyRemote(_ actions: [MergeAction]) throws {
            guard !actions.isEmpty else { return }

            // Before the plan, and outside its transaction: a store that only ever
            // receives would otherwise never prune, because the deletion paths that
            // do it are the ones it never takes. `MergeEngine` drops expired records
            // before it plans, so nothing in `actions` is a record this could
            // contradict.
            pruneExpiredTombstones()

            var rejectedConcealed = 0
            try database.transaction {
                for action in actions {
                    try apply(action, rejectedConcealed: &rejectedConcealed)
                }
            }
            // A peer's tombstone removes rows too, and their files with them.
            sweepFileCache()

            if rejectedConcealed > 0 {
                SkrepkaLog.store.error(
                    "Refused \(rejectedConcealed) concealed items offered by a peer; concealed content does not sync."
                )
            }
        }

        /// Records an item learned from a peer, with whatever payload bytes came
        /// with it.
        ///
        /// Writes no tombstone and applies no retention, the same division
        /// ``applyRemote(_:)`` keeps: eviction is a local policy decision and does
        /// not belong on the path that learns something.
        ///
        /// A second offer of content already held is not a no-op: metadata is
        /// eager and payload is lazy (design §7), so `applyRemote`'s `.insert`
        /// writes the row with `bytes` still NULL and the bytes arrive here later,
        /// on a fetch the transport decided to make. This is the only method that
        /// writes them, so returning early would make the lazy half of §7
        /// unimplementable — the row would sit in the picker forever with a
        /// preview and nothing to paste.
        /// Returns true if the offer was accepted, including when its bytes were already held.
        @discardableResult
        public func capture(_ meta: SyncClipMeta, payloads: [RepresentationKey: Data]) throws -> Bool {
            guard !meta.isConcealed else {
                SkrepkaLog.store.error(
                    "Refused a concealed item offered by a peer; concealed content does not sync."
                )
                return false
            }
            return try database.transaction {
                guard try !isCoveredByDeletion(meta) else { return false }
                if let held = try clipRow(contentHash: meta.contentHash) {
                    guard !held.isConcealed, WireTimestamp(held.createdAt) <= WireTimestamp(meta.createdAt)
                    else { return false }
                    try fillPayload(of: held, from: meta, payloads: payloads)
                    if meta.createdAt > held.createdAt {
                        try bumpCreatedAt(contentHash: meta.contentHash, to: meta.createdAt)
                    }
                } else {
                    try insertLearned(meta, payloads: payloads)
                }
                try recordBundledPicture(of: meta, payloads: payloads)
                return true
            }
        }

        /// Writes bytes into representations that have none yet.
        ///
        /// `bytes IS NULL` in the `WHERE` is what makes this safe to call on a row
        /// this machine captured itself: a representation already holding bytes is
        /// never overwritten, so a peer cannot replace local content by offering
        /// the same `contentHash`. Caller owns the transaction.
        ///
        /// An upsert rather than an update: a representation the row was learned
        /// without, such as a bundle withheld under a file-size limit, has no row
        /// to update. Held bytes are never replaced, so a peer cannot overwrite
        /// what this device captured, and a row of this device's own takes no
        /// file reference at all.
        ///
        /// - Parameters:
        ///   - held: the row to fill.
        ///   - meta: the offer that names the representations.
        ///   - payloads: the bytes that arrived.
        private func fillPayload(
            of held: SQLiteClipRow,
            from meta: SyncClipMeta,
            payloads: [RepresentationKey: Data]
        ) throws {
            // shortcut: a file reference refused here is fetched again each round; record refusals if that shows up.
            let isOwn = isOwnRow(held)
            let arrived = SQLiteRepresentationMapping.rows(from: meta, payloads: payloads)
                .filter { row in
                    guard let bytes = row.bytes else { return false }
                    return !isOwn || !ForeignFileGuard.withoutFileReferences([row.type: bytes]).isEmpty
                }
            guard !arrived.isEmpty else { return }
            let statement = try database.prepare(
                """
                INSERT INTO clip_representation (clip_id, "type", byte_count, bytes) VALUES (?, ?, ?, ?)
                ON CONFLICT (clip_id, "type") DO UPDATE SET bytes = excluded.bytes, byte_count = excluded.byte_count
                WHERE clip_representation.bytes IS NULL
                """
            )
            for row in arrived {
                try statement.bind(row.bindings(clipID: held.id))
                try statement.run()
            }
        }

        // MARK: - Actions

        private func apply(_ action: MergeAction, rejectedConcealed: inout Int) throws {
            switch action {
            case .insert(let meta):
                try insert(meta, rejectedConcealed: &rejectedConcealed)
            case .bumpCreatedAt(let contentHash, let date):
                try bumpCreatedAt(contentHash: contentHash, to: date)
            case .applyPin(let contentHash, let register):
                try applyPin(contentHash: contentHash, register: register)
            case .deleteLocally(let contentHash):
                try deleteLocally(contentHash: contentHash)
            case .recordTombstone(let tombstone):
                try upsertTombstone(tombstone)
            case .dropTombstone(let contentHash):
                try dropTombstone(contentHash: contentHash)
            }
        }

        /// Inserts visible peer metadata unless the hash is already held or covered by a live deletion.
        private func insert(_ meta: SyncClipMeta, rejectedConcealed: inout Int) throws {
            guard !meta.isConcealed else {
                rejectedConcealed += 1
                return
            }
            guard try clipRow(contentHash: meta.contentHash) == nil,
                try !isCoveredByDeletion(meta)
            else { return }
            try insertLearned(meta, payloads: [:])
        }

        /// A repeat copy on a peer moved the item up.
        ///
        /// Guarded by `created_at < ?` rather than `<> ?`: `createdAt` merges by
        /// max, so a plan applied twice, or two plans arriving out of order, cannot
        /// move a row backwards.
        private func bumpCreatedAt(contentHash: String, to date: Date) throws {
            try database.run(
                "UPDATE clip SET created_at = ? WHERE content_hash = ? AND created_at < ?",
                [.value(date), .value(contentHash), .value(date)]
            )
        }

        /// Adopts the merged pin register wholesale — value, timestamp and author.
        ///
        /// Writing only `is_pinned` would leave the local register stamped with the
        /// old time and device, so the next merge would compute the same action
        /// again and the pin would never converge.
        private func applyPin(contentHash: String, register: LWWRegister<Bool>) throws {
            guard let row = try clipRow(contentHash: contentHash) else { return }
            if row.pinnedAt != nil {
                let held = SQLiteClipMapping.pinRegister(
                    from: row, localDeviceID: localDeviceID ?? register.deviceID
                )
                guard held.merged(with: register) == register else { return }
            }
            try database.run(
                """
                UPDATE clip SET is_pinned = ?, pinned_at = ?, pinned_by = ? WHERE content_hash = ?
                """,
                [
                    .value(register.value),
                    .value(register.timestamp),
                    .value(register.deviceID.hex),
                    .value(contentHash),
                ]
            )
        }

        /// Removes content a live tombstone covers, and its payload with it —
        /// `clip_representation` cascades.
        ///
        /// Writes no tombstone of its own. The plan carries `.recordTombstone`
        /// separately when one is needed, and writing a second one here would
        /// restamp somebody else's deletion with this device's clock and identity.
        private func deleteLocally(contentHash: String) throws {
            guard let row = try clipRow(contentHash: contentHash) else { return }
            if let deletedAt = try heldTombstone(contentHash: contentHash)?.deletedAt {
                guard TombstoneExpiry.covers(createdAt: row.createdAt, deletedAt: deletedAt, at: Date())
                else { return }
            }
            try database.run("DELETE FROM clip WHERE content_hash = ?", [.value(contentHash)])
        }

        /// Removes the currently held tombstone for the hash if its retention window has passed.
        private func dropTombstone(contentHash: String) throws {
            guard let deletion = try heldTombstone(contentHash: contentHash), deletion.isExpired(at: Date())
            else { return }
            try database.run("DELETE FROM tombstone WHERE content_hash = ?", [.value(contentHash)])
        }

        /// Whether this device recorded `row`, so a peer may attach no file to it.
        ///
        /// - Parameter row: the stored row.
        /// - Returns: false for a row another device recorded, or one that may
        ///   have been learned from a peer claiming this device.
        private func isOwnRow(_ row: SQLiteClipRow) -> Bool {
            guard let origin = row.originDeviceID else { return true }
            guard let localDeviceID else { return row.fileURLStrings != nil }
            return origin == localDeviceID.hex
                && !ForeignFileGuard.mayBeLearned(pinnedBy: row.pinnedBy, fileURLStrings: row.fileURLStrings)
        }

        /// Whether a live tombstone suppresses the offered clip version.
        private func isCoveredByDeletion(_ meta: SyncClipMeta) throws -> Bool {
            guard let deletion = try heldTombstone(contentHash: meta.contentHash) else { return false }
            return TombstoneExpiry.covers(
                createdAt: meta.createdAt, deletedAt: deletion.deletedAt, at: Date())
        }

        /// Writes the clip row and its representation index for content this store
        /// did not have.
        ///
        /// The index is written even when no bytes came with it. An empty one would
        /// be a claim that the item can serve nothing, so a peer would never fetch
        /// it and the row would sync as a permanent ghost — the same trap
        /// `HistoryStore+Sync`'s backfill exists to get out of.
        private func insertLearned(_ meta: SyncClipMeta, payloads: [RepresentationKey: Data]) throws {
            try insert(
                SQLiteClipRow.make(from: meta),
                representations: SQLiteRepresentationMapping.rows(from: meta, payloads: payloads)
            )
        }
    }

#endif
