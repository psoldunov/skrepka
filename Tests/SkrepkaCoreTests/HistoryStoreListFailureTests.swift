#if canImport(SwiftData)
    import Foundation
    import SkrepkaSync
    import Testing

    @testable import SkrepkaCore

    @Suite("SwiftData list failure recovery")
    @MainActor
    struct HistoryStoreListFailureTests {
        /// Proves a refused copy stays out of the list and the next successful transaction.
        /// - Throws: Fixture setup or an unexpected store error.
        @Test("A failed capture cannot appear or commit later")
        func failedCapture() async throws {
            let fixture = try SaveFailureFixture()
            defer { fixture.cleanUp() }
            #expect(await fixture.store.capture(EngineFixtures.item("stored", at: Date())))
            try fixture.rejectWrites(to: "ZCLIPRECORD", operation: "INSERT")
            #expect(await !fixture.store.capture(EngineFixtures.item("refused", at: Date())))
            #expect(fixture.store.items.map(\.text) == ["stored"])
            try fixture.allowWrites()
            #expect(await fixture.store.capture(EngineFixtures.item("accepted", at: Date())))
            let reopened = try HistoryStore(location: fixture.location, retention: .unlimited)
            #expect(reopened.items.map(\.text) == ["accepted", "stored"])
        }

        /// Proves a refused pin restores the displayed value and cannot commit later.
        /// - Throws: Fixture setup or an unexpected store error.
        @Test("A failed pin stays unpinned after another capture")
        func failedPin() async throws {
            let fixture = try SaveFailureFixture()
            defer { fixture.cleanUp() }
            #expect(await fixture.store.capture(EngineFixtures.item("stored", at: Date())))
            let id = try #require(fixture.store.items.first?.id)
            try fixture.rejectWrites(to: "ZCLIPRECORD", operation: "UPDATE")
            fixture.store.togglePin(id)
            #expect(fixture.store.items.first?.isPinned == false)
            try fixture.allowWrites()
            #expect(await fixture.store.capture(EngineFixtures.item("accepted", at: Date())))
            let reopened = try HistoryStore(location: fixture.location, retention: .unlimited)
            #expect(reopened.items.first(where: { $0.id == id })?.isPinned == false)
        }

        /// Proves a later failed merge batch keeps saved batches visible and discards refused rows.
        /// - Throws: Fixture setup or an unexpected store error.
        @Test("A failed later merge batch displays only committed batches")
        func failedMergeBatch() throws {
            let fixture = try SaveFailureFixture()
            defer { fixture.cleanUp() }
            try fixture.rejectWrites(
                to: "ZCLIPRECORD", operation: "INSERT", condition: "NEW.ZTEXT = 'refused'")
            let saved = (0..<100).map { EngineFixtures.meta("saved \($0)", at: Date()) }
            let actions = (saved + [EngineFixtures.meta("refused", at: Date())]).map(MergeAction.insert)
            #expect(throws: (any Error).self) { try fixture.store.applyRemote(actions) }
            #expect(Set(fixture.store.items.map(\.text)) == Set((0..<100).map { "saved \($0)" }))
            try fixture.allowWrites()
            try fixture.store.savePairedPeer(EngineFixtures.peer(named: "another"))
            let reopened = try HistoryStore(location: fixture.location, retention: .unlimited)
            #expect(Set(reopened.items.map(\.text)) == Set((0..<100).map { "saved \($0)" }))
        }

        /// Proves an unreadable table leaves the last projection visible until reading recovers.
        /// - Throws: Fixture setup or an unexpected store error.
        @Test("A failed reload keeps the last list")
        func failedReload() async throws {
            let fixture = try SaveFailureFixture()
            defer { fixture.cleanUp() }
            #expect(await fixture.store.capture(EngineFixtures.item("stored", at: Date())))
            try fixture.execute("ALTER TABLE ZCLIPRECORD RENAME TO hidden_clips")
            fixture.store.reload()
            #expect(fixture.store.items.map(\.text) == ["stored"])
            try fixture.execute("ALTER TABLE hidden_clips RENAME TO ZCLIPRECORD")
            #expect(await fixture.store.capture(EngineFixtures.item("accepted", at: Date())))
            #expect(fixture.store.items.map(\.text) == ["accepted", "stored"])
        }
    }
#endif
