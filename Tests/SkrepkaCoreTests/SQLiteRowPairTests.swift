// SQLite only: the SwiftData store writes the record it looked up, so it cannot
// reach another row by its content hash.
#if os(Linux)

    import Foundation
    import SkrepkaSync
    import Testing

    @testable import SkrepkaCore

    @Suite("SQLite history store: two rows with the same content")
    struct SQLiteRowPairTests {
        /// Nothing in the schema forbids two rows for one content hash.
        @Test("Rewriting a row leaves another with the same content concealed and pinned")
        func updatesOneRowOfAPair() async throws {
            let store = try SQLiteHistoryStore(
                location: nil, retention: .unlimited, localDeviceID: EngineFixtures.localDevice)
            let copy = EngineFixtures.item("secret", at: EngineFixtures.at(1))
            let visible = ClipState(copy, imageSize: nil, originDeviceID: EngineFixtures.localDevice)
            var concealed = visible
            concealed.isConcealed = true
            concealed.isPinned = true
            let first = SQLiteClipRow(contentHash: copy.contentHash, clip: visible)
            let second = SQLiteClipRow(contentHash: copy.contentHash, clip: concealed)
            try await store.insert(first, representations: [])
            try await store.insert(second, representations: [])

            try await store.applyRemote([
                .bumpCreatedAt(contentHash: copy.contentHash, to: EngineFixtures.at(2))
            ])
            #expect(await store.capture(EngineFixtures.item("secret", at: EngineFixtures.at(3))))

            #expect(try await store.clipRow(id: first.id)?.clip.createdAt == EngineFixtures.at(3))
            #expect(try await store.clipRow(id: second.id) == second)
        }
    }

#endif
