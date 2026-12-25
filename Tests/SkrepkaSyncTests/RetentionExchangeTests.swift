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
