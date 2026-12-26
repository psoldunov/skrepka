import Foundation
import SkrepkaSync
import Testing

@testable import SkrepkaCore

/// When the retention policy runs, on every engine.
extension HistoryStoringTests {
    @Test("A sweep ages entries out with nothing copied", arguments: HistoryStoreEngine.all)
    func sweepAgesEntriesOut(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(
            engine, retention: RetentionPolicy(maximumItems: nil, maximumAge: 100))
        let now = Date()
        for (text, age) in [("pinned", 3.0), ("old", 2), ("new", 1)] {
            #expect(await store.capture(EngineFixtures.item(text, at: now.addingTimeInterval(-age))))
        }
        await store.togglePin(try #require(try await store.summaries().last?.id))

        #expect(try await store.sweepRetention(now: now) == 0)
        #expect(try await store.sweepRetention(now: now.addingTimeInterval(98.5)) == 1)

        #expect(try await store.summaries().map(\.text) == ["pinned", "new"])
        #expect(try await store.tombstones(since: nil).isEmpty)
    }

    @Test("Peer rows respect the cap before a repeat local copy", arguments: HistoryStoreEngine.all)
    func syncAppliesRetention(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(
            engine, retention: RetentionPolicy(maximumItems: 1, maximumAge: nil))
        #expect(await store.capture(EngineFixtures.item("mine", at: EngineFixtures.at(1))))
        try await store.applyRemote([
            .insert(EngineFixtures.meta("theirs", at: EngineFixtures.at(2))),
            .insert(EngineFixtures.meta("theirs too", at: EngineFixtures.at(3))),
        ])
        #expect(try await store.summaries().map(\.text) == ["theirs too"])

        #expect(await store.capture(EngineFixtures.item("mine", at: EngineFixtures.at(4))))

        #expect(try await store.summaries().map(\.text) == ["mine"])
        #expect(try await store.tombstones(since: nil).isEmpty)
    }
}
