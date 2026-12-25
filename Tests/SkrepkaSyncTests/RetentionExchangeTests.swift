import Foundation
import SkrepkaTestSupport
import Testing

@testable import SkrepkaSync

@Suite(.temporaryFolders)
struct RetentionExchangeTests {
    typealias Contract = HistoryStoringContractTests
    /// Verifies that raising a local limit fetches previously skipped payloads.
    @Test("Old offers cost no payload fetches until the local limit is raised")
    func raisingLimitFetchesOlderRows() async throws {
        let harness = try await LoopbackHarness()
        defer { harness.shutdown() }
        let store = FakeHistoryStore()
        await store.setRetention(maximumItems: 1, maximumAge: nil)
        let local = SyncClipMeta(
            contentHash: String(
                repeating: "f",
                count: 64),
            kind: "text",
            preview: "newer",
            createdAt: harness.now.addingTimeInterval(1),
            isPinned: .neverPinned(on: harness.clientIdentity.deviceID),
            originDeviceID: harness.clientIdentity.deviceID)
        await store.capture(local, payloads: [:])
        let pair = try await harness.connectedPair(
            serverPolicy: .pinned([harness.clientIdentity.deviceID]),
            clientPolicy: .pinned([harness.serverIdentity.deviceID]))
        let responder = harness.responder(for: pair.serverSide)
        async let served: Void = try responder.serve()
        let initiator = try harness.initiator(for: pair.client, expecting: harness.serverIdentity.deviceID)
        _ = try await initiator.handshake()
        let runtime = FileSyncExchangeTests.runtime(
            harness: harness, store: store, fileSync: FileSyncPolicy())
        for _ in 0..<2 { _ = try await SyncExchange(runtime: runtime, initiator: initiator).run() }
        #expect(await harness.serverStore.payloadReads == 0)
        #expect(await store.syncIndex(since: nil).count == 1)
        await store.setRetention(maximumItems: 2, maximumAge: nil)
        _ = try await SyncExchange(runtime: runtime, initiator: initiator).run()
        #expect(await harness.serverStore.payloadReads == 1)
        #expect(
            await store.payload(for: LoopbackHarness.contentHash, key: LoopbackHarness.representation)
                == LoopbackHarness.payload)
        #expect(await store.syncIndex(since: nil).count == 2)
        #expect(await store.tombstones(since: nil).isEmpty)
        await pair.close()
        _ = try? await served
    }
    /// Index exchanges report row changes independently of newly learned entries.
    @Test("Pin, unpin, copy time and deletion changes notify history observers")
    func reportsEveryHistoryChange() async throws {
        let harness = try await LoopbackHarness()
        defer { harness.shutdown() }
        let older = Contract.meta("older", bytes: Data("older".utf8), at: harness.now.addingTimeInterval(-1))
        let store = FakeHistoryStore(items: [older])
        await store.setRetention(maximumItems: 1, maximumAge: nil)
        let pair = try await harness.connectedPair(
            serverPolicy: .pinned([harness.clientIdentity.deviceID]),
            clientPolicy: .pinned([harness.serverIdentity.deviceID]))
        let responder = harness.responder(for: pair.serverSide)
        async let served: Void = try responder.serve()
        let initiator = try harness.initiator(for: pair.client, expecting: harness.serverIdentity.deviceID)
        _ = try await initiator.handshake()
        let runtime = FileSyncExchangeTests.runtime(
            harness: harness, store: store, fileSync: FileSyncPolicy())
        let exchange = SyncExchange(runtime: runtime, initiator: initiator)
        #expect(try await exchange.run().changes == 2)
        #expect(try await exchange.run().changes == 0)
        try await Self.checkPinChanges(harness: harness, exchange: exchange)
        await harness.serverStore.applyRemote([
            .bumpCreatedAt(
                contentHash: LoopbackHarness.contentHash,
                to: harness.now.addingTimeInterval(3))
        ])
        #expect(try await exchange.run().changes == 1)
        await harness.serverStore.applyRemote([
            .deleteLocally(contentHash: LoopbackHarness.contentHash),
            .recordTombstone(
                Tombstone(
                    contentHash: LoopbackHarness.contentHash,
                    deletedAt: harness.now.addingTimeInterval(4),
                    deviceID: harness.serverIdentity.deviceID)),
        ])
        #expect(try await exchange.run().changes == 1)
        #expect(try await exchange.run().changes == 0)
        await pair.close()
        _ = try? await served
    }

    /// A disconnected payload fetch must not hide a merge that already committed.
    @Test("history changes are reported even when a payload fetch fails")
    func reportsBeforeFailedFetch() async throws {
        let harness = try await LoopbackHarness()
        defer { harness.shutdown() }
        let pair = try await harness.connectedPair(
            serverPolicy: .pinned([harness.clientIdentity.deviceID]),
            clientPolicy: .pinned([harness.serverIdentity.deviceID]))
        let responder = harness.responder(for: pair.serverSide)
        async let served: Void = try responder.serve()
        let initiator = try harness.initiator(for: pair.client, expecting: harness.serverIdentity.deviceID)
        _ = try await initiator.handshake()
        let extraBytes = Data("extra".utf8)
        let extra = Contract.meta("extra", bytes: extraBytes, at: harness.now)
        await harness.serverStore.capture(extra, payloads: [Contract.key: extraBytes])
        let removed = Contract.meta("removed", bytes: Data("gone".utf8), at: harness.now)
        await harness.serverStore.applyRemote([
            .recordTombstone(
                Tombstone(
                    contentHash: removed.contentHash,
                    deletedAt: harness.now,
                    deviceID: harness.serverIdentity.deviceID))
        ])
        let runtime = FileSyncExchangeTests.runtime(
            harness: harness, store: FakeHistoryStore(items: [removed]), fileSync: FileSyncPolicy())
        let (reports, sink) = AsyncStream<Int>.makeStream()
        let exchange = SyncExchange(
            runtime: runtime,
            initiator: initiator,
            onMerged: { _, changes in sink.yield(changes) },
            onFetched: { _, _ in await pair.close() })
        await #expect(throws: (any Error).self) { try await exchange.run() }
        sink.finish()
        #expect(await reports.reduce(into: []) { $0.append($1) } == [3])
        await pair.close()
        _ = try? await served
    }

    /// Checks pin and unpin notifications without counting them as new entries.
    /// - Parameters:
    ///   - harness: The connected sender and receiving store fixture.
    ///   - exchange: The receiver's established index exchange.
    private static func checkPinChanges(harness: LoopbackHarness, exchange: SyncExchange) async throws {
        for (index, pinned) in [true, false].enumerated() {
            await harness.serverStore.applyRemote([
                .applyPin(
                    contentHash: LoopbackHarness.contentHash,
                    register: LWWRegister(
                        value: pinned,
                        timestamp: harness.now.addingTimeInterval(Double(index + 1)),
                        deviceID: harness.serverIdentity.deviceID))
            ])
            let result = try await exchange.run()
            #expect(result.changes == 1)
            #expect(result.learned == 0)
            var activity = PeerActivity()
            activity.note(.synced(learned: result.learned, changes: result.changes), at: harness.now)
            #expect(activity.received == 1)
            activity.note(.synced(learned: 0, changes: 0), at: harness.now)
            #expect(activity.received == 1)
            #expect(try await exchange.run().changes == 0)
        }
    }

    /// Verifies that filling bytes leaves retention to the next sweep.
    @Test("Filling an existing retained row does not run retention")
    func fillingBytesDoesNotSweep() async throws {
        let store = FakeHistoryStore()
        await store.setRetention(maximumItems: 1, maximumAge: 100)
        let bytes = Data("held".utf8)
        let meta = Contract.meta("held", bytes: bytes, at: Contract.epoch)
        await store.mergeRemote(items: [meta], tombstones: [], receivedAt: Contract.epoch)
        #expect(await store.capture(meta, payloads: [Contract.key: bytes]))
        #expect(await store.payload(for: meta.contentHash, key: Contract.key) == bytes)
        #expect(await store.syncIndex(since: nil).count == 1)
        await store.setRetention(maximumItems: 1, maximumAge: 100)
        #expect(await store.syncIndex(since: nil).isEmpty)
    }
}
