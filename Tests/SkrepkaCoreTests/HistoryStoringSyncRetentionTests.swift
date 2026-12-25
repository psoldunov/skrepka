import Foundation
import SkrepkaSync
import Testing

@testable import SkrepkaCore

extension HistoryStoringTests {
    @Test("Sync keeps only the newest unpinned rows without tombstones", arguments: HistoryStoreEngine.all)
    func syncRespectsRetention(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(
            engine, retention: RetentionPolicy(maximumItems: 1, maximumAge: nil))
        #expect(await store.capture(EngineFixtures.item("mine", at: EngineFixtures.at(2))))
        let result = try await store.mergeRemote(
            items: [
                EngineFixtures.meta("old", at: EngineFixtures.at(1)),
                EngineFixtures.meta("new", at: EngineFixtures.at(3)),
            ],
            tombstones: [],
            receivedAt: EngineFixtures.at(4))
        #expect(try await store.summaries().map(\.text) == ["new"])
        #expect(!result.actions.contains(.insert(EngineFixtures.meta("old", at: EngineFixtures.at(1)))))
        #expect(try await store.tombstones(since: nil).isEmpty)
        #expect(try await !store.capture(EngineFixtures.meta("old", at: EngineFixtures.at(1)), payloads: [:]))
    }
    @Test("Age limits skip old offers while pins cross", arguments: HistoryStoreEngine.all)
    func syncAgeLimitAndPins(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(
            engine, retention: RetentionPolicy(maximumItems: 1, maximumAge: 100))
        let now = Date()
        let old = EngineFixtures.meta("old", at: now.addingTimeInterval(-101))
        let pinned = EngineFixtures.meta("pinned", pinned: true, at: now.addingTimeInterval(-200))
        let fresh = EngineFixtures.meta("new", at: now)
        let result = try await store.mergeRemote(
            items: [old, pinned, fresh], tombstones: [], receivedAt: now)
        #expect(try await store.summaries().map(\.text) == ["pinned", "new"])
        #expect(!result.actions.contains(.insert(old)))
        #expect(try await store.tombstones(since: nil).isEmpty)
    }
    @Test(
        "A surviving older tombstone does not exempt a row from retention", arguments: HistoryStoreEngine.all)
    func retentionAfterRecopy(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(
            engine, retention: RetentionPolicy(maximumItems: 1, maximumAge: nil))
        let now = Date()
        try await store.recordTombstone(
            Tombstone(
                contentHash: EngineFixtures.contentHash("mine"),
                deletedAt: now.addingTimeInterval(-3),
                deviceID: EngineFixtures.peerDevice))
        #expect(await store.capture(EngineFixtures.item("mine", at: now.addingTimeInterval(-2))))
        try await store.mergeRemote(
            items: [EngineFixtures.meta("new", at: now.addingTimeInterval(-1))],
            tombstones: [],
            receivedAt: now)
        #expect(try await store.summaries().map(\.text) == ["new"])
    }
}
