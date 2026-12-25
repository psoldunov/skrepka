import Foundation
import SkrepkaTestSupport
import Testing

@testable import SkrepkaProbe
@testable import SkrepkaSync

@Suite(.temporaryFolders)
struct RetentionExchangeTests {
    @Test("Old offers cost no payload fetches until the local limit is raised")
    func raisingLimitFetchesOlderRows() async throws {
        let harness = try await LoopbackHarness()
        defer { harness.shutdown() }
        let store = try ProbeStore(url: TemporaryFolders.path("retention.json"))
        try await store.setRetention(maximumItems: 1, maximumAge: nil)
        let local = SyncClipMeta(
            contentHash: String(
                repeating: "f",
                count: 64),
            kind: "text",
            preview: "newer",
            createdAt: harness.now.addingTimeInterval(1),
            isPinned: .neverPinned(on: harness.clientIdentity.deviceID),
            originDeviceID: harness.clientIdentity.deviceID)
        try await store.add(local, payloads: [:])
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
        try await store.setRetention(maximumItems: 2, maximumAge: nil)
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
}
