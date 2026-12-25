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
        let pushed = EngineFixtures.meta("old", at: EngineFixtures.at(1))
        try await store.capture(pushed, payloads: [EngineFixtures.plainTextKey: Data("old".utf8)])
        #expect(try await store.summaries().map(\.text) == ["new"])
        #expect(try await store.payload(for: pushed.contentHash, key: EngineFixtures.plainTextKey) == nil)
    }
    @Test("Unlimited retention keeps every offered row", arguments: HistoryStoreEngine.all)
    /// Verifies that a merge with neither limit set drops and evicts nothing.
    /// - Parameter engine: The store engine under test.
    func unlimitedRetentionKeepsOffers(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        #expect(await store.capture(EngineFixtures.item("mine", at: EngineFixtures.at(2))))
        try await store.mergeRemote(
            items: [EngineFixtures.meta("old", at: EngineFixtures.at(1))],
            tombstones: [],
            receivedAt: EngineFixtures.at(3))
        #expect(try await store.summaries().map(\.text) == ["mine", "old"])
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
    @Test("Filling an existing row does not run a retention sweep", arguments: HistoryStoreEngine.all)
    func fillingBytesDoesNotSweep(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(
            engine, retention: RetentionPolicy(maximumItems: 1, maximumAge: 100))
        let meta = EngineFixtures.meta("held", at: EngineFixtures.at(1))
        try await store.mergeRemote(items: [meta], tombstones: [], receivedAt: EngineFixtures.at(2))
        let bytes = Data("held".utf8)
        #expect(try await store.capture(meta, payloads: [EngineFixtures.plainTextKey: bytes]))
        #expect(try await store.payload(for: meta.contentHash, key: EngineFixtures.plainTextKey) == bytes)
        #expect(try await store.summaries().map(\.text) == ["held"])
        #expect(try await store.sweepRetention(now: Date()) == 1)
    }
}
