#if os(Linux)
    import Foundation
    import SkrepkaSync
    import Testing

    @testable import SkrepkaCore

    @Suite("SQLite visible history changes")
    struct SQLiteHistoryChangesTests {
        /// Observes bytes arriving after an unchanged index exchange through the store's public stream.
        @Test("Late payload bytes announce a visible change")
        func latePayloadAnnounces() async throws {
            let store = try SQLiteHistoryStore(
                location: nil,
                retention: .unlimited,
                localDeviceID: EngineFixtures.localDevice)
            let meta = EngineFixtures.meta("late", at: Date())
            try await store.applyRemote([.insert(meta)])
            let changes = store.historyChanges
            var initial = changes.makeAsyncIterator()
            #expect(await initial.next() != nil)
            try await store.capture(meta, payloads: [EngineFixtures.plainTextKey: Data("late".utf8)])
            #expect(await Self.hasChange(changes))
            #expect(try await store.summaries().count == 1)
        }

        /// Checks mutations at the store boundary rather than at daemon call sites.
        /// - Parameter operation: The clip mutation whose committed notification is required.
        @Test(
            "Every clip write announces",
            arguments: ["capture", "pin", "toggle", "delete", "clear", "retention", "relay", "merge"])
        func clipWritesAnnounce(operation: String) async throws {
            let store = try SQLiteHistoryStore(
                location: nil,
                retention: .unlimited,
                localDeviceID: EngineFixtures.localDevice)
            let item = EngineFixtures.item("held", at: Date().addingTimeInterval(-100))
            #expect(await store.capture(item))
            let changes = store.historyChanges
            var initial = changes.makeAsyncIterator()
            #expect(await initial.next() != nil)
            switch operation {
            case "capture": #expect(await store.capture(EngineFixtures.item("new", at: Date())))
            case "pin": try await store.setPinned(item.id, to: true)
            case "toggle": await store.togglePin(item.id)
            case "delete": try await store.deleteChecked(item.id)
            case "clear": _ = try await store.clearChecked(keepingPinned: false)
            case "retention":
                _ = try await store.setRetention(RetentionPolicy(maximumItems: nil, maximumAge: 1))
            case "relay": try await store.applyRemote([.deleteLocally(contentHash: item.contentHash)])
            default: try await store.applyRemote([.insert(EngineFixtures.meta("peer", at: Date()))])
            }
            #expect(await Self.hasChange(changes))
        }

        /// Keeps index no-ops, tombstone upkeep and pairing outside visible history invalidation.
        @Test("No-op and unrelated writes stay silent")
        func unrelatedWritesStaySilent() async throws {
            let store = try SQLiteHistoryStore(
                location: nil,
                retention: .unlimited,
                localDeviceID: EngineFixtures.localDevice)
            let item = EngineFixtures.item("held", at: Date())
            #expect(await store.capture(item))
            let index = try await store.syncIndex(since: nil)
            let changes = store.historyChanges
            var initial = changes.makeAsyncIterator()
            #expect(await initial.next() != nil)
            _ = try await store.mergeRemote(items: index, tombstones: [], receivedAt: Date())
            try await store.setPinned(item.id, to: false)
            try await store.deleteChecked(UUID())
            let tombstone = Tombstone(
                contentHash: EngineFixtures.contentHash("gone"),
                deletedAt: Date(),
                deviceID: EngineFixtures.localDevice)
            try await store.applyRemote([.recordTombstone(tombstone)])
            try await store.recordTombstone(tombstone)
            try await store.savePairedPeer(EngineFixtures.peer(named: "Peer"))
            #expect(await !Self.hasChange(changes))
        }

        /// Keeps a burst bounded while preserving an invalidation for its final committed state.
        @Test("The store buffers one invalidation during a burst")
        func buffersOneInvalidation() async throws {
            let store = try SQLiteHistoryStore(location: nil, retention: .unlimited)
            for index in 0..<100 {
                #expect(await store.capture(EngineFixtures.item("burst \(index)", at: Date())))
            }
            #expect(await Self.hasChange(store.historyChanges))
            #expect(await !Self.hasChange(store.historyChanges))
            #expect(try await store.summaries().count == 100)
        }

        /// Waits briefly for a committed notification without hanging a failed regression.
        /// - Parameter changes: A subscription established before the operation under test.
        /// - Returns: Whether a change arrived before the deadline.
        private static func hasChange(_ changes: AsyncStream<Void>) async -> Bool {
            await withTaskGroup(of: Bool.self) { group in
                group.addTask {
                    for await _ in changes { return true }
                    return false
                }
                group.addTask {
                    try? await Task.sleep(for: .milliseconds(100))
                    return false
                }
                let result = await group.next() ?? false
                group.cancelAll()
                return result
            }
        }
    }
#endif
