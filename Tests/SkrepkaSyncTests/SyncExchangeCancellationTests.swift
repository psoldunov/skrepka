import Foundation
import Testing

@testable import SkrepkaSync

@Suite("Cancelled exchanges stop history writes", .timeLimit(.minutes(1)))
struct SyncExchangeCancellationTests {
    enum Scenario: Sendable {
        case index, payload, relay
    }

    /// Cancels a receiver while the peer holds an offer or payload, then releases the reply.
    /// Closing the pair ends the responder with an expected transport error, ignored during teardown.
    /// - Parameter scenario: Which peer reply to hold and whether it contains a relay.
    @Test(arguments: [Scenario.index, .payload, .relay])
    func cancellationPreventsWrites(scenario: Scenario) async throws {
        let harness = try await LoopbackHarness()
        defer { harness.shutdown() }
        let checkpoint = Checkpoint()
        let serverStore = HeldExchangeStore(
            base: Self.offeredStore(harness: harness, scenario: scenario),
            checkpoint: checkpoint,
            holdingPayload: scenario != .index)
        let pair = try await harness.connectedPair(
            serverPolicy: .pinned([harness.clientIdentity.deviceID]),
            clientPolicy: .pinned([harness.serverIdentity.deviceID]))
        let responder = harness.responder(for: pair.serverSide, store: serverStore)
        async let served: Void = try responder.serve()
        let initiator = try harness.initiator(for: pair.client, expecting: harness.serverIdentity.deviceID)
        _ = try await initiator.handshake()
        let store = FakeHistoryStore()
        let runtime = FileSyncExchangeTests.runtime(
            harness: harness, store: store, fileSync: FileSyncPolicy())
        let exchange = Task { try await SyncExchange(runtime: runtime, initiator: initiator).run() }
        await checkpoint.reached()
        exchange.cancel()
        await checkpoint.open()
        let result = await exchange.result
        await pair.close()
        _ = try? await served
        Self.expectCancellation(result, scenario: scenario)
        let index = await store.syncIndex(since: nil)
        #expect(index.count == (scenario == .index ? 0 : 1))
        #expect(await store.tombstones(since: nil).isEmpty)
        let hash =
            scenario == .relay ? UniversalClipboardRelayTests.meta().contentHash : LoopbackHarness.contentHash
        let key = scenario == .relay ? UniversalClipboardRelayTests.fileList : LoopbackHarness.representation
        #expect(index.first?.contentHash == (scenario == .index ? nil : hash))
        #expect(await store.payload(for: hash, key: key) == nil)
    }

    /// Creates a relay offer from the existing staged-file fixture, or uses the harness text offer.
    /// - Parameters:
    ///   - harness: The connected devices and original history.
    ///   - scenario: The reply being tested.
    /// - Returns: The peer history to serve.
    private static func offeredStore(harness: LoopbackHarness, scenario: Scenario) -> FakeHistoryStore {
        guard scenario == .relay else { return harness.serverStore }
        let key = UniversalClipboardRelayTests.fileList
        let bytes = Data(UniversalClipboardRelayTests.staged.absoluteString.utf8)
        let meta = UniversalClipboardRelayTests.meta(
            createdAt: harness.now,
            representations: [RepresentationDescriptor(key: key, byteCount: bytes.count)])
        return FakeHistoryStore(items: [meta], payloads: [meta.contentHash: [key: bytes]])
    }

    /// Checks the exchange reports cancellation while preserving its completed merge count.
    /// - Parameters:
    ///   - result: The cancelled exchange's completion.
    ///   - scenario: Whether a merge should already have committed.
    private static func expectCancellation(
        _ result: Result<SyncExchange.Outcome, any Error>, scenario: Scenario
    ) {
        switch result {
        case .success(let outcome):
            #expect(scenario != .index)
            #expect(outcome.learned == 1)
            #expect(outcome.payloadFailure is CancellationError)
        case .failure(let error):
            #expect(error is CancellationError)
        }
    }
}

/// Holds one server reply without making cancellation close the transport.
private struct HeldExchangeStore: HistoryStoring {
    let base: FakeHistoryStore
    let checkpoint: Checkpoint
    let holdingPayload: Bool

    /// Reads the index and holds it when testing cancellation before merge.
    /// - Parameter cursor: The exclusive index cursor.
    /// - Returns: The underlying index after the checkpoint opens.
    func syncIndex(since cursor: Date?) async -> [SyncClipMeta] {
        let items = await base.syncIndex(since: cursor)
        if !holdingPayload { await checkpoint.pass() }
        return items
    }

    /// Reads bytes and holds them when testing cancellation before capture.
    /// - Parameters:
    ///   - contentHash: The requested clip.
    ///   - key: The requested representation.
    /// - Returns: The underlying bytes after the checkpoint opens.
    func payload(for contentHash: String, key: RepresentationKey) async -> Data? {
        let bytes = await base.payload(for: contentHash, key: key)
        if holdingPayload { await checkpoint.pass() }
        return bytes
    }

    /// Forwards a merge to the underlying history.
    /// - Parameters:
    ///   - items: Offered clips.
    ///   - tombstones: Offered deletions.
    ///   - receivedAt: The merge clock.
    /// - Returns: The original index and applied actions.
    func mergeRemote(
        items: [SyncClipMeta],
        tombstones: [Tombstone],
        receivedAt: Date
    ) async -> (localItems: [SyncClipMeta], actions: [MergeAction]) {
        await base.mergeRemote(items: items, tombstones: tombstones, receivedAt: receivedAt)
    }

    /// Applies actions to the underlying history.
    /// - Parameter actions: The history writes.
    func applyRemote(_ actions: [MergeAction]) async { await base.applyRemote(actions) }

    /// Reads deletions from the underlying history.
    /// - Parameter cursor: The exclusive deletion cursor.
    /// - Returns: Matching tombstones.
    func tombstones(since cursor: Date?) async -> [Tombstone] { await base.tombstones(since: cursor) }

    /// Records a deletion in the underlying history.
    /// - Parameter tombstone: The deletion to record.
    func recordTombstone(_ tombstone: Tombstone) async { await base.recordTombstone(tombstone) }

    /// Records payloads in the underlying history.
    /// - Parameters:
    ///   - meta: The clip metadata.
    ///   - payloads: The representation bytes.
    /// - Returns: Whether capture was accepted.
    func capture(_ meta: SyncClipMeta, payloads: [RepresentationKey: Data]) async -> Bool {
        await base.capture(meta, payloads: payloads)
    }
}
