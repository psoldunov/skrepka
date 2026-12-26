// Exercises the SwiftData store, so it is fenced off Linux like the store is.
#if canImport(SwiftData)

    import Foundation
    import SkrepkaSync
    import Testing

    @testable import SkrepkaCore

    /// Shared setup for the store's sync and pairing suites.
    enum SyncFixtures {
        /// Opens an in-memory SwiftData store.
        ///
        /// - Parameters:
        ///   - deviceID: This device's identity.
        ///   - retention: The store's limits.
        /// - Returns: The store.
        /// - Throws: The store's opening error.
        @MainActor
        static func makeStore(
            deviceID: SyncDeviceID? = EngineFixtures.localDevice,
            retention: RetentionPolicy = .unlimited
        ) throws -> HistoryStore {
            let store = try HistoryStore(location: nil, retention: retention)
            store.localDeviceID = deviceID
            return store
        }
    }

#endif
