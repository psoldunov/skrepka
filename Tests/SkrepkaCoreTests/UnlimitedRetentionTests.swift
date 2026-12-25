#if canImport(SwiftData)
    import Foundation
    import Observation
    import Testing

    @testable import SkrepkaCore

    @Suite("Unlimited retention")
    @MainActor
    struct UnlimitedRetentionTests {
        /// An unlimited sweep must not read the observable, sorted history projection.
        @Test("unlimited sweep does not depend on history")
        func sweepDoesNotReadHistory() async throws {
            let store = try HistoryStore(location: nil, retention: .unlimited)
            await confirmation("history was not read", expectedCount: 0) { changed in
                withObservationTracking {
                    #expect(store.sweepRetention() == 0)
                } onChange: {
                    changed()
                }
                #expect(await store.capture(EngineFixtures.item("new copy", at: Date())))
            }
        }
    }
#endif
