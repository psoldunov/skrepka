import Foundation
import SkrepkaSync
import Testing

@testable import SkrepkaCore

/// A pin against the copies of the same content made around it, on two devices.
extension HistoryStoringTests {
    private static let text = "pinned once"

    @Test("A pin made on a peer survives a copy made before it arrived", arguments: HistoryStoreEngine.all)
    func pinOutlivesACopyOnThePeer(engine: HistoryStoreEngine) async throws {
        let (here, there) = try await Self.twoStores(engine)
        let now = Date()
        #expect(await here.capture(EngineFixtures.item(Self.text, at: now.addingTimeInterval(-60))))
        try await Self.exchange(here, there)
        try await Self.pin(there)

        #expect(await here.capture(EngineFixtures.item(Self.text, at: now.addingTimeInterval(60))))
        try await Self.exchange(here, there)

        #expect(try await here.summaries().map(\.isPinned) == [true])
        #expect(try await there.summaries().map(\.isPinned) == [true])
    }

    @Test(
        "A pin survives the live push of a later copy, whoever learns of the pin first",
        arguments: HistoryStoreEngine.all, [true, false])
    func pinOutlivesALivePush(engine: HistoryStoreEngine, isKnownThere: Bool) async throws {
        let (here, there) = try await Self.twoStores(engine)
        let now = Date()
        #expect(await here.capture(EngineFixtures.item(Self.text, at: now.addingTimeInterval(-60))))
        try await Self.pin(here)
        if isKnownThere { try await Self.exchange(here, there) }

        let again = EngineFixtures.item(Self.text, at: now.addingTimeInterval(60))
        #expect(await here.capture(again))
        let stored = try #require(try await here.summaries().first)
        let push = try #require(again.livePush(storedAs: stored, from: EngineFixtures.localDevice))
        #expect(try await there.capture(push.meta, payloads: push.payloads))
        try await Self.exchange(here, there)

        #expect(try await here.summaries().map(\.isPinned) == [true])
        #expect(try await there.summaries().map(\.isPinned) == [true])
    }

    /// Stores for ``EngineFixtures/localDevice`` and ``EngineFixtures/peerDevice``.
    private static func twoStores(
        _ engine: HistoryStoreEngine
    ) async throws -> (here: any HistoryStoreConforming, there: any HistoryStoreConforming) {
        (try await makeStore(engine), try await makeStore(engine, deviceID: EngineFixtures.peerDevice))
    }

    /// Pins the one row `store` holds.
    private static func pin(_ store: any HistoryStoreConforming) async throws {
        await store.togglePin(try #require(try await store.summaries().first).id)
    }

    /// One exchange each way, both from what was held before it.
    private static func exchange(
        _ first: any HistoryStoreConforming, _ second: any HistoryStoreConforming
    ) async throws {
        let (offer, answer) = (try await first.syncIndex(since: nil), try await second.syncIndex(since: nil))
        try await first.mergeRemote(items: answer, tombstones: [], receivedAt: Date())
        try await second.mergeRemote(items: offer, tombstones: [], receivedAt: Date())
    }
}
