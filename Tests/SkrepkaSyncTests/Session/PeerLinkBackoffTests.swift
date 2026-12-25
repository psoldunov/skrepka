import Foundation
import SkrepkaTestSupport
import Testing

@testable import SkrepkaSync

@Suite(.temporaryFolders)
struct PeerLinkBackoffTests {
    @Test("Reachability evidence preserves backoff after an exchange fails")
    /// Verifies that a real handshake followed by a storage failure keeps its retry delay.
    func exchangeFailureKeepsBackoff() async throws {
        let (alpha, beta) = try await twoDevices()
        try await alpha.pair(with: beta)
        try await alpha.whenSynced(with: beta)
        let held = try #require(await alpha.session.stack?.runtime)
        let sighting = try #require(await alpha.session.state.peer(beta.deviceID)?.sighting)
        let runtime = SyncRuntime(
            certificate: held.certificate,
            pairing: held.pairing,
            trust: held.trust,
            store: UnreadableHistoryStore(),
            group: held.group)
        let (attempts, attempted) = AsyncStream<ContinuousClock.Instant>.makeStream()
        let (failures, failed) = AsyncStream<(ContinuousClock.Instant, Bool)>.makeStream()
        let link = PeerLink(
            peerDeviceID: beta.deviceID,
            runtime: runtime,
            resolve: { try await alpha.discovery.resolve(sighting.peer, timeout: .seconds(2)) },
            onEvent: { event in
                if case .connecting = event { attempted.yield(.now) }
                if case .failed(let error) = event {
                    failed.yield((.now, error is UnreadableHistoryStore.Failure))
                }
            },
            onPushFetched: { _, _ in }
        )
        await link.start()
        _ = try await attempts.next()
        let failure = try await failures.next()
        try await Task.sleep(for: .milliseconds(100))
        await link.retryNow()
        let retry = try await attempts.next()
        await link.stop()
        #expect(failure.1)
        #expect(failure.0.duration(to: retry) >= .milliseconds(1800))
    }
}

/// A history whose disk operations fail, even though its transport is healthy.
private struct UnreadableHistoryStore: HistoryStoring {
    struct Failure: Error {}

    /// Fails a read for the supplied cursor instead of returning an index.
    /// - Parameter cursor: The requested lower date bound.
    /// - Throws: The simulated disk failure.
    func syncIndex(since cursor: Date?) throws -> [SyncClipMeta] { throw Failure() }

    /// Fails a merge of supplied rows and tombstones at the supplied clock.
    /// - Parameters:
    ///   - items: Offered rows.
    ///   - tombstones: Offered deletions.
    ///   - receivedAt: The merge clock.
    /// - Throws: The simulated disk failure.
    func mergeRemote(
        items: [SyncClipMeta], tombstones: [Tombstone], receivedAt: Date
    ) throws -> (localItems: [SyncClipMeta], actions: [MergeAction]) { throw Failure() }

    /// Fails writes for the supplied merge actions.
    /// - Parameter actions: The requested writes.
    /// - Throws: The simulated disk failure.
    func applyRemote(_ actions: [MergeAction]) throws { throw Failure() }

    /// Fails a deletion read for the supplied cursor.
    /// - Parameter cursor: The requested lower date bound.
    /// - Throws: The simulated disk failure.
    func tombstones(since cursor: Date?) throws -> [Tombstone] { throw Failure() }

    /// Fails persistence of the supplied deletion.
    /// - Parameter tombstone: The deletion to record.
    /// - Throws: The simulated disk failure.
    func recordTombstone(_ tombstone: Tombstone) throws { throw Failure() }

    /// Fails a payload read for the supplied content and representation.
    /// - Parameters:
    ///   - contentHash: The requested content.
    ///   - key: The requested representation.
    /// - Throws: The simulated disk failure.
    func payload(for contentHash: String, key: RepresentationKey) throws -> Data? { throw Failure() }

    /// Fails capture of a supplied offer and its bytes.
    /// - Parameters:
    ///   - meta: The offered row.
    ///   - payloads: The offered bytes.
    /// - Throws: The simulated disk failure.
    func capture(_ meta: SyncClipMeta, payloads: [RepresentationKey: Data]) throws -> Bool {
        throw Failure()
    }
}
