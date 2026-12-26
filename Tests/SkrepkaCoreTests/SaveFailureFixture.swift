#if canImport(SwiftData)
    import Foundation
    import SQLite3
    import Testing

    @testable import SkrepkaCore

    /// A real SwiftData store with removable SQLite write rejection.
    @MainActor
    struct SaveFailureFixture {
        let directory: URL
        let location: URL
        let store: HistoryStore

        /// Opens an isolated disk store under the workspace scratch directory.
        /// - Throws: A filesystem or SwiftData opening error.
        init() throws {
            directory = URL(filePath: FileManager.default.currentDirectoryPath)
                .appending(path: ".context/mac-save-failure-tests/\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            location = directory.appending(path: "history.store")
            store = try HistoryStore(location: location, retention: .unlimited)
        }

        /// Exceeds SQLite's maximum blob length without allocating a large payload.
        private static let refusedBlobLength = Int32.max

        /// Rejects a selected kind of write until `allowWrites` removes the trigger.
        ///
        /// The trigger produces SQLITE_TOOBIG rather than a constraint failure,
        /// which Core Data treats as an optimistic conflict and retries fatally.
        /// Table names deliberately match the installed SwiftData backing schema;
        /// trigger creation fails explicitly if that schema changes.
        /// - Parameters:
        ///   - table: The Core Data table to protect.
        ///   - operation: The SQLite INSERT, UPDATE or DELETE operation.
        ///   - condition: An optional SQL expression selecting the rows to reject.
        /// - Throws: A SQLite setup error, including a changed framework table name.
        func rejectWrites(to table: String, operation: String, condition: String = "1") throws {
            try execute(
                """
                CREATE TRIGGER reject_test_write BEFORE \(operation) ON \(table)
                WHEN \(condition) BEGIN SELECT zeroblob(\(Self.refusedBlobLength)); END
                """
            )
        }

        /// Restores normal writes on the same open SwiftData context.
        /// - Throws: A SQLite error removing the trigger.
        func allowWrites() throws {
            try execute("DROP TRIGGER reject_test_write")
        }

        /// Removes the test's store files and reports cleanup failures.
        func cleanUp() {
            do {
                try FileManager.default.removeItem(at: directory)
            } catch {
                Issue.record(error)
            }
        }

        /// Executes fixture SQL through a separate connection to the real store.
        /// - Parameter sql: Trusted test SQL to execute.
        /// - Throws: A SQLite error with its result code and diagnostic.
        func execute(_ sql: String) throws {
            var database: OpaquePointer?
            let opened = sqlite3_open(location.path, &database)
            defer { sqlite3_close(database) }
            guard opened == SQLITE_OK else {
                throw NSError(domain: "SaveFailureFixture", code: Int(opened))
            }
            let result = sqlite3_exec(database, sql, nil, nil, nil)
            guard result == SQLITE_OK else {
                throw NSError(
                    domain: "SaveFailureFixture",
                    code: Int(result),
                    userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(database))]
                )
            }
        }
    }
#endif
