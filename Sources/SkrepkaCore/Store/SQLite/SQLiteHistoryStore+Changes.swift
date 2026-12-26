#if os(Linux)
    import Foundation

    extension SQLiteHistoryStore {
        /// Subscribes to committed changes to visible rows or their payload bytes.
        /// - Returns: An independent stream of history invalidations, without clipboard contents.
        public func historyChanges() -> AsyncStream<Void> {
            let (stream, continuation) = AsyncStream<Void>.makeStream()
            let id = UUID()
            historyObservers[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeHistoryObserver(id) }
            }
            return stream
        }

        /// Tracks row and payload writes transactionally, including prepared statements and cascades.
        /// - Parameter database: The connection whose visible history is observed.
        static func installHistoryObservation(on database: SQLiteDatabase) throws {
            try database.execute("CREATE TEMP TABLE history_revision (value INTEGER NOT NULL)")
            try database.execute("INSERT INTO history_revision VALUES (0)")
            for table in ["clip", "clip_representation"] {
                for operation in ["INSERT", "UPDATE", "DELETE"] {
                    try database.execute(
                        """
                        CREATE TEMP TRIGGER history_\(table)_\(operation) AFTER \(operation) ON main.\(table)
                        BEGIN UPDATE history_revision SET value = value + 1; END
                        """)
                }
            }
        }

        /// Commits clip writes and announces only transactions that changed visible history.
        /// - Parameter body: The synchronous writes made under store isolation.
        /// - Returns: The result of the committed operation.
        func writeHistory<T>(_ body: () throws -> T) throws -> T {
            let before = try historyRevision()
            let result = try database.transaction(body)
            if try historyRevision() != before {
                for observer in historyObservers.values { observer.yield(()) }
            }
            return result
        }

        /// Reads the connection-local revision, which rolls back with failed clip transactions.
        /// - Returns: The number of visible row writes since this connection opened.
        private func historyRevision() throws -> Int {
            let statement = try database.prepare("SELECT value FROM history_revision")
            _ = try statement.step()
            return statement.integer(0) ?? 0
        }

        /// Removes a completed subscription.
        /// - Parameter id: The subscription's identity.
        private func removeHistoryObserver(_ id: UUID) {
            historyObservers[id] = nil
        }
    }
#endif
