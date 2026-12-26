#if os(Linux)

    import Foundation
    import Logging
    import SkrepkaSync

    /// Linux clipboard persistence, with committed row and payload invalidations.
    /// SQLiteDatabase is confined to this actor; macOS uses the observable HistoryStore.
    public actor SQLiteHistoryStore {
        let database: SQLiteDatabase
        var historyObservers: [UUID: AsyncStream<Void>.Continuation] = [:]
        /// Settable at runtime through ``setRetention(_:)``, which also applies
        /// it — see `SQLiteHistoryStore+Retention.swift`.
        var retention: RetentionPolicy

        /// This device's identity, absent before sync loads its certificate.
        /// Captures still work without it; syncIndex then throws deviceIdentityUnavailable.
        public private(set) var localDeviceID: SyncDeviceID?
        /// See ``setFileCache(_:)``.
        var fileCache: FileCache?

        /// Opens a history database and installs connection-local change tracking.
        /// - Parameters:
        ///   - location: The database file, or nil for a private in-memory store.
        ///   - retention: The local history limits.
        ///   - localDeviceID: This device's identity, when sync has loaded it.
        public init(
            location: URL?,
            retention: RetentionPolicy = .default,
            localDeviceID: SyncDeviceID? = nil
        ) throws {
            self.retention = retention
            self.localDeviceID = localDeviceID

            if let location { try Self.prepareOnDisk(location) }
            database = try SQLiteDatabase(path: location?.path ?? ":memory:")
            try HistorySchema.install(on: database)
            try Self.installHistoryObservation(on: database)
        }

        /// Precreates the directory at 0700 and the history database at 0600.
        /// The database contains plaintext clipboard contents. SQLite's CREATE flag otherwise
        /// uses the umask, which commonly permits other users to read them. Existing files are
        /// preserved; SQLite derives WAL and shared-memory sidecar modes from the database.
        /// - Parameter location: The database file to prepare before SQLite opens it.
        private static func prepareOnDisk(_ location: URL) throws {
            let manager = FileManager.default
            try manager.createDirectory(
                at: location.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: NSNumber(value: 0o700)]
            )
            guard !manager.fileExists(atPath: location.path) else { return }
            guard
                manager.createFile(
                    atPath: location.path,
                    contents: nil,
                    attributes: [.posixPermissions: NSNumber(value: 0o600)]
                )
            else {
                throw LocationError.cannotCreateStoreFile(path: location.path)
            }
        }

        /// What the store refuses to open rather than open unsafely.
        public enum LocationError: Error, Equatable {
            /// Refuses SQLite's potentially world-readable CREATE fallback when precreation fails.
            case cannotCreateStoreFile(path: String)
        }

        public func setLocalDeviceID(_ deviceID: SyncDeviceID?) {
            localDeviceID = deviceID
        }

        // MARK: - Reading

        /// Projects history in display order, with pinned entries first and insertion order breaking ties.
        /// - Returns: The same ClipProjection ordering used by the macOS store.
        public func summaries() throws -> [ClipSummary] {
            let rows = try clipRows(.everything, trailing: "ORDER BY created_at DESC, rowid ASC")
            return ClipProjection(ordered: rows.map(\.summary)).items
        }

        /// Loads a row's representations and file list for paste preparation.
        /// - Parameter id: The history row to load.
        /// - Returns: Nil for an absent row or read failure; an empty payload for unfetched bytes.
        public func contents(for id: UUID) -> ClipContents? {
            do {
                guard let row = try clipRow(id: id) else { return nil }
                return ClipContents(
                    payload: SQLiteRepresentationMapping.payload(
                        from: try representationRows(clipID: id)
                    ),
                    fileURLs: row.fileURLs
                ).trustingOnlyFileList(pinnedBy: row.clip.pinnedBy)
            } catch {
                SkrepkaLog.store.error("Failed to load payload: \(error.localizedDescription)")
                return nil
            }
        }

        // MARK: - Mutation

        /// Flips the pin and stamps its sync register in one announced transaction.
        /// - Parameter id: The history row to pin or unpin.
        public func togglePin(_ id: UUID) {
            do {
                guard let row = try clipRow(id: id) else { return }
                try setPinned(id, to: !row.clip.isPinned)
            } catch {
                SkrepkaLog.store.error("Failed to update entry: \(error.localizedDescription)")
            }
        }

        public func delete(_ id: UUID) {
            do {
                try deleteChecked(id)
            } catch {
                SkrepkaLog.store.error("Failed to delete entry: \(error.localizedDescription)")
            }
        }

        /// Removes everything, optionally sparing pinned entries.
        public func clear(keepingPinned: Bool = true) {
            do {
                _ = try clearChecked(keepingPinned: keepingPinned)
            } catch {
                SkrepkaLog.store.error("Failed to clear history: \(error.localizedDescription)")
            }
        }
    }

#endif
