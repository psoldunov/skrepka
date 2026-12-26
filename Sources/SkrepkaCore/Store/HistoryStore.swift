// SwiftData is the macOS persistence engine and stays that way (D-3, D-9).
#if canImport(SwiftData)

    import Foundation
    import SkrepkaSync
    import SwiftData
    import os

    /// The clipboard history: persistence, de-duplication, pinning and eviction.
    ///
    /// Main-actor because it owns `ModelContainer.mainContext` and publishes
    /// ``items`` straight to the picker. The capture path is in
    /// `HistoryStore+Capture.swift` and the projection that keeps ``items`` in
    /// step with the database in `HistoryStore+Projection.swift`; the sync
    /// surface is in `HistoryStore+Sync.swift`, `HistoryStore+Merge.swift` and
    /// `HistoryStore+Pairing.swift`.
    ///
    /// `Sendable` is spelled out here rather than left implied by the main-actor
    /// isolation: `HistoryStoring` and `PairedDeviceStoring` both refine
    /// `Sendable`, their conformances live in other files, and Swift 6.4 refuses
    /// a `Sendable` conformance that is implied from anywhere but the class's
    /// own file.
    @MainActor
    @Observable
    // Not redundant under Swift 6.4, whatever the rule believes; see above.
    // swiftlint:disable:next redundant_sendable
    public final class HistoryStore: Sendable {
        /// Newest first, pinned entries hoisted to the top.
        ///
        /// A view of ``projection``, so SwiftUI observes it through that: the
        /// picker's `withObservationTracking` on `items` fires when the store
        /// publishes a new projection.
        public var items: [ClipSummary] { projection.items }

        /// The same list before the hoist, kept so a mutation can be applied as a
        /// delta rather than refetched. See ``ClipProjection``, and
        /// `HistoryStore+Projection.swift` for the one method that writes it.
        var projection = ClipProjection.empty

        /// The last successful clear; pending local copies cannot cross it.
        var lastClearedAt: Date?

        #if DEBUG
            /// Turned on by tests: every mutation then re-derives the projection
            /// from the store and records the first disagreement.
            ///
            /// Off in the app's own debug builds, because re-deriving is precisely
            /// the cost `project(upserts:removals:)` exists to avoid.
            var verifiesProjection = false
            /// The first drift seen since ``verifiesProjection`` was turned on.
            var projectionDrift: ProjectionDrift?
        #endif

        public var retention: RetentionPolicy {
            didSet { sweepRetention() }
        }

        /// This device's sync identity, once it has one.
        ///
        /// `nil` until the sync stack loads or generates a certificate —
        /// `SyncDeviceID` is SHA-256 over that certificate's DER encoding and
        /// cannot be invented here. While it is `nil` the store still works: it
        /// captures, pins and deletes as usual, but it stamps no origin device on
        /// new rows, writes no tombstones, and ``syncIndex(since:)`` throws
        /// ``HistoryStoreSyncError/deviceIdentityUnavailable``.
        public var localDeviceID: SyncDeviceID?

        /// Where files received from peers are written. Nil until the app sets
        /// it, and then every removal of a row removes that row's files — see
        /// ``sweepFileCache()``.
        public var fileCache: FileCache?

        /// Not private: `HistoryStore+Relays.swift` hands it to a scan that reads
        /// through a context of its own, off the main actor.
        let container: ModelContainer
        /// Not private: the capture path that uses it is
        /// `HistoryStore+Capture.swift`, and an extension in another file cannot
        /// see a private member.
        let thumbnailRenderer: ThumbnailRenderer
        /// File inspection can stall on a mounted volume. Keep that work off
        /// the renderer used by inline images and payloads received from peers.
        let fileCaptureRenderer = ThumbnailRenderer()
        var context: ModelContext { container.mainContext }

        /// - Parameter location: where the SQLite store lives, or nil for memory
        ///   only (used by tests).
        public init(
            location: URL?,
            retention: RetentionPolicy = .default,
            thumbnailRenderer: ThumbnailRenderer = ThumbnailRenderer()
        ) throws {
            self.retention = retention
            self.thumbnailRenderer = thumbnailRenderer

            let configuration: ModelConfiguration =
                if let location {
                    ModelConfiguration(url: location)
                } else {
                    ModelConfiguration(isStoredInMemoryOnly: true)
                }
            // Three entities since sync landed. Adding the two new ones and the
            // optional properties on `ClipRecord` — four for sync, then
            // `stackIcons` and `fileURLStrings` for multi-file copies — is a
            // lightweight migration on macOS 26, measured against a populated
            // throwaway store and recorded as OQ-9, so there is deliberately no
            // `SchemaMigrationPlan` here. Every one of them is optional with no
            // default, which is what keeps it lightweight; a new property with a
            // non-optional type would not be.
            container = try ModelContainer(
                for: ClipRecord.self,
                TombstoneRecord.self,
                PairedDeviceRecord.self,
                configurations: configuration
            )
            reload()
        }

        /// Default on-disk location: `~/Library/Application Support/<bundle-id>/skrepka.store`.
        public static func defaultStoreURL(bundleID: String) throws -> URL {
            let support = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let directory = support.appending(path: bundleID, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory.appending(path: "skrepka.store", directoryHint: .notDirectory)
        }

        // MARK: - Reading

        /// Loads everything an entry needs to be pasted. Only called when
        /// something is pasted.
        ///
        /// - Parameter id: the row.
        /// - Returns: its contents, or nil when it is gone or cannot be read.
        ///
        /// The payload and the file list together, because a copy of several
        /// files pastes as several items and the payload carries only the first
        /// — see ``ClipContents``.
        public func contents(for id: UUID) -> ClipContents? {
            do {
                guard let record = try record(withID: id) else { return nil }
                return ClipContents(
                    payload: try ClipRecordMapping.decodePayload(record.payloadData),
                    fileURLs: ClipRecordMapping.fileURLs(from: record)
                ).trustingOnlyFileList(pinnedBy: record.pinnedBy)
            } catch {
                SkrepkaLog.store.error("Failed to load payload: \(error.localizedDescription)")
                return nil
            }
        }

        // MARK: - Mutation

        /// Flips the pin and stamps the last-writer-wins register that carries it
        /// to peers.
        ///
        /// Writing ``ClipRecord/isPinned`` alone would leave the register frozen
        /// at whatever wrote it last, so the pin would never win a merge and the
        /// change would silently fail to propagate.
        public func togglePin(_ id: UUID) {
            mutate(id) { record in
                record.isPinned.toggle()
                record.pinnedAt = Date()
                record.pinnedBy = localDeviceID?.hex
            }
        }

        /// Removes the row identified by `id` and records its deletion for peers.
        public func delete(_ id: UUID) {
            do {
                guard let record = try record(withID: id) else { return }
                // Read before the row goes, and `isConcealed` with the hash: a
                // concealed row gets no tombstone, and the only place that is
                // knowable is here.
                let deletion = (record.contentHash, record.isConcealed, record.createdAt)
                context.delete(record)
                // A deletion is a fact peers have to learn, or the next sync brings
                // it straight back. Eviction is not — see sweepRetention().
                try recordDeletions(of: [deletion])
                try context.save()
                project(removals: [id])
            } catch {
                // The removal and its tombstone have to land together or not at
                // all: a row deleted without one is a row the next sync brings
                // back, and `mainContext` autosaves, so a staged delete would
                // commit on its own. Rolling back leaves the entry visible, which
                // the user can act on; the alternative is silent resurrection.
                context.rollback()
                reload()
                SkrepkaLog.store.error("Failed to delete entry: \(error.localizedDescription)")
            }
            // Deletion is what grows the tombstone table, so it is what clears it.
            // After the save, in its own transaction: tidying must not roll back a
            // removal the user asked for.
            pruneExpiredTombstones()
        }

        /// Removes everything, optionally sparing pinned entries.
        /// - Parameter keepingPinned: Whether pinned entries survive the clear.
        ///
        /// Hashes are read before the rows go: clearing is a deletion, so it
        /// writes a tombstone per row except for concealed content. The same
        /// fetch supplies the row IDs the projection needs for removal.
        ///
        /// Rows and tombstones land together or not at all. On failure the
        /// context rolls back so autosave cannot commit a deletion without its
        /// tombstone and let the next sync resurrect the row.
        ///
        /// Clearing writes the most tombstones at once, so it prunes expired
        /// ones afterwards, separately from the transaction that removes rows.
        public func clear(keepingPinned: Bool = true) {
            let clearedAt = Date()
            do {
                let predicate: Predicate<ClipRecord>? =
                    keepingPinned ? #Predicate { !$0.isPinned } : nil
                let doomed = try context.fetch(FetchDescriptor<ClipRecord>(predicate: predicate))
                let deletions = doomed.map { record in
                    (record.contentHash, record.isConcealed, record.createdAt)
                }
                let ids = Set(doomed.map(\.id))
                try context.delete(model: ClipRecord.self, where: predicate)
                try recordDeletions(of: deletions)
                try context.save()
                lastClearedAt = clearedAt
                project(removals: ids)
            } catch {
                context.rollback()
                reload()
                SkrepkaLog.store.error("Failed to clear history: \(error.localizedDescription)")
            }
            pruneExpiredTombstones()
        }

        // MARK: - Internals

        /// Edits one row, saves it and publishes the change.
        ///
        /// A failed save rolls back and reloads, for the reason `capture(_:)`
        /// does: the edit would otherwise stay staged in `mainContext`.
        ///
        /// - Parameters:
        ///   - id: The row to edit. Nothing happens when there is none.
        ///   - change: The edit to make.
        private func mutate(_ id: UUID, _ change: (ClipRecord) -> Void) {
            do {
                guard let record = try record(withID: id) else { return }
                change(record)
                try context.save()
                project(upserts: [ClipRecordMapping.summary(from: record)])
            } catch {
                context.rollback()
                reload()
                SkrepkaLog.store.error("Failed to update entry: \(error.localizedDescription)")
            }
        }

        /// One row by id. Not private: `HistoryStore+Projection.swift` reads a
        /// thumbnail through it when a picker row draws.
        func record(withID id: UUID) throws -> ClipRecord? {
            var descriptor = FetchDescriptor<ClipRecord>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            return try context.fetch(descriptor).first
        }

        /// The lookup identity across machines. `applyRemote(_:)` runs it for every
        /// action, which is why it is not private.
        func recordMatching(contentHash: String) throws -> ClipRecord? {
            var descriptor = FetchDescriptor<ClipRecord>(
                predicate: #Predicate { $0.contentHash == contentHash }
            )
            descriptor.fetchLimit = 1
            return try context.fetch(descriptor).first
        }
    }

#endif
