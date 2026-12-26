import Foundation
import SkrepkaSync
import Testing

@testable import SkrepkaCore

/// `mergeRemote`: one round from a peer's offer to the rows it leaves.
extension HistoryStoringTests {
    @Test("A merge learns, updates and deletes in one round", arguments: HistoryStoreEngine.all)
    func mergeAppliesAWholeOffer(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        let now = Date()
        #expect(await store.capture(EngineFixtures.item("shared", at: now.addingTimeInterval(-60))))
        #expect(await store.capture(EngineFixtures.item("doomed", at: now.addingTimeInterval(-50))))
        let shared = EngineFixtures.meta("shared", pinned: true, at: now.addingTimeInterval(-10))
        let new = EngineFixtures.meta("new", at: now.addingTimeInterval(-20))
        let deletion = Tombstone(
            contentHash: EngineFixtures.contentHash("doomed"),
            deletedAt: now.addingTimeInterval(-5),
            deviceID: EngineFixtures.peerDevice)

        let merged = try await store.mergeRemote(
            items: [shared, new], tombstones: [deletion], receivedAt: now)

        #expect(merged.localItems.map(\.preview) == ["shared", "doomed"])
        let index = try await store.syncIndex(since: nil)
        #expect(index.map(\.preview) == ["new", "shared"])
        #expect(index.last?.createdAt == shared.createdAt)
        #expect(index.last?.isPinned == shared.isPinned)
        #expect(try await store.tombstones(since: nil) == [deletion])
    }

    @Test("Merging the same offer again changes nothing", arguments: HistoryStoreEngine.all)
    func mergeIsIdempotent(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        let now = Date()
        let offer = EngineFixtures.meta("offered", pinned: true, at: now.addingTimeInterval(-10))
        try await store.mergeRemote(items: [offer], tombstones: [], receivedAt: now)
        let first = try await store.summaries()

        let again = try await store.mergeRemote(items: [offer], tombstones: [], receivedAt: now)

        #expect(again.actions.isEmpty)
        #expect(try await store.summaries() == first)
    }

    /// A peer may name content this device holds as a secret. Neither the row
    /// nor the tombstones may show that it is here.
    @Test("A merge leaves a concealed row alone", arguments: HistoryStoreEngine.all)
    func mergeLeavesConcealedRowsAlone(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        let now = Date()
        let secret = EngineFixtures.item("hunter2", concealed: true, at: now.addingTimeInterval(-60))
        #expect(await store.capture(secret))
        let held = try await store.summaries()

        let merged = try await store.mergeRemote(
            items: [EngineFixtures.meta("hunter2", pinned: true, at: now)], tombstones: [], receivedAt: now)

        #expect(merged.localItems.isEmpty)
        #expect(try await store.summaries() == held)
        #expect(try await store.syncIndex(since: nil).isEmpty)
        #expect(try await store.tombstones(since: nil).isEmpty)
    }

    /// An exchange with no writes leaves retention to its scheduled sweep.
    /// - Parameter engine: The store implementation to exercise.
    @Test("Empty merge and apply do not sweep history", arguments: HistoryStoreEngine.all)
    func emptyPlansLeaveRetentionAlone(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(
            engine, retention: RetentionPolicy(maximumItems: nil, maximumAge: 100))
        let now = Date()
        let offer = EngineFixtures.meta("held", at: now)
        try await store.mergeRemote(items: [offer], tombstones: [], receivedAt: now)
        let held = try await store.summaries()
        let result = try await store.mergeRemote(
            items: [offer], tombstones: [], receivedAt: now.addingTimeInterval(200))
        #expect(result.actions.isEmpty)
        try await store.applyRemote([])
        #expect(try await store.summaries() == held)
        let oldStore = try await Self.makeStore(
            engine, retention: RetentionPolicy(maximumItems: nil, maximumAge: 100))
        let oldOffer = EngineFixtures.meta("old held", at: EngineFixtures.epoch)
        try await oldStore.mergeRemote(items: [oldOffer], tombstones: [], receivedAt: EngineFixtures.epoch)
        try await oldStore.applyRemote([])
        #expect(try await oldStore.summaries().map(\.text) == ["old held"])
    }

    /// Longer than one SwiftData batch, with a deletion whose tombstone lands
    /// batches before the row it removes.
    @Test("A plan longer than one batch lands whole", arguments: HistoryStoreEngine.all)
    func longPlanLandsWhole(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        let now = Date()
        #expect(await store.capture(EngineFixtures.item("doomed", at: now.addingTimeInterval(-900))))
        let offers = (0..<250).map {
            EngineFixtures.meta("offer \($0)", at: now.addingTimeInterval(-Double($0) - 1))
        }
        let deletions = (["doomed"] + (0..<150).map { "gone \($0)" }).map {
            Tombstone(
                contentHash: EngineFixtures.contentHash($0),
                deletedAt: now,
                deviceID: EngineFixtures.peerDevice)
        }

        try await store.mergeRemote(items: offers, tombstones: deletions, receivedAt: now)

        #expect(try await store.summaries().map(\.text) == offers.map(\.preview))
        #expect(try await store.tombstones(since: nil).count == deletions.count)
    }
}
