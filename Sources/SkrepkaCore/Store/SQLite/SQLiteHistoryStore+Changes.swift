#if os(Linux)
    import Foundation

    extension SQLiteHistoryStore {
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
                historyContinuation.yield(())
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

    }
#endif
