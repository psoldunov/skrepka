import Foundation
import SkrepkaProbe
import SkrepkaTestSupport
import Testing

@testable import SkrepkaSync

@Suite(.temporaryFolders)
struct PeerLinkBackoffTests {
    /// Verifies retry timing and accumulation before or after a committed merge.
    /// - Parameter afterMerge: Whether only payload reads fail, after metadata commits.
    @Test("Failed exchanges keep accumulating backoff", arguments: [false, true])
    func exchangeFailureKeepsBackoff(afterMerge: Bool) async throws {
        let (alpha, beta) = try await twoDevices()
        try await alpha.pair(with: beta)
        try await alpha.whenSynced(with: beta)
        let bytes = Data("retry".utf8)
        let meta = HistoryStoringContractTests.meta("retry", bytes: bytes, at: Date())
        _ = try await beta.store.capture(meta, payloads: [HistoryStoringContractTests.key: bytes])
        let held = try #require(await alpha.session.stack?.runtime)
        let sighting = try #require(await alpha.session.state.peer(beta.deviceID)?.sighting)
        let runtime = try Self.failingRuntime(from: held, afterMerge: afterMerge)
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
        TemporaryFolders.atEnd { await link.stop() }
        await link.start()
        _ = try await attempts.next()
        let failure = try await failures.next()
        try await Task.sleep(for: .milliseconds(100))
        await link.retryNow()
        let retry = try await attempts.next()
        let secondFailure = try await failures.next()
        #expect(await link.retryDelay() == PeerLink.retryDelays[1])
        await link.stop()
        #expect(secondFailure.1)
        #expect(failure.1)
        #expect(failure.0.duration(to: retry) >= .milliseconds(1800))
    }

    /// Reuses a device's transport with a history that fails before or after merging.
    /// - Parameters:
    ///   - held: The live device's sync services.
    ///   - afterMerge: Whether metadata commits before payload reads fail.
    /// - Returns: The runtime to exercise through a real peer link.
    /// - Throws: Failure to create the metadata store.
    private static func failingRuntime(from held: SyncRuntime, afterMerge: Bool) throws -> SyncRuntime {
        let merging = afterMerge ? try ProbeStore(url: TemporaryFolders.path("partial-merge")) : nil
        return SyncRuntime(
            certificate: held.certificate,
            pairing: held.pairing,
            trust: held.trust,
            store: UnreadableHistoryStore(merging: merging),
            group: held.group)
    }

    @Test("A successful exchange resets the backoff")
    /// Verifies that a sync after two failed attempts puts the delay back to the first step.
    func successfulExchangeResetsBackoff() async throws {
        let (alpha, beta) = try await twoDevices()
        try await alpha.pair(with: beta)
        try await alpha.whenSynced(with: beta)
        let runtime = try #require(await alpha.session.stack?.runtime)
        let sighting = try #require(await alpha.session.state.peer(beta.deviceID)?.sighting)
        let (failures, failed) = AsyncStream<Void>.makeStream()
        let (syncs, synced) = AsyncStream<Void>.makeStream()
        let resolutions = ResolutionCounter()
        let reported = Checkpoint()
        let link = PeerLink(
            peerDeviceID: beta.deviceID,
            runtime: runtime,
            resolve: {
                if await resolutions.next() <= 2 {
                    throw DiscoveryError.resolutionTimedOut(peer: "beta")
                }
                return try await alpha.discovery.resolve(sighting.peer, timeout: .seconds(2))
            },
            onEvent: { event in
                if case .failed = event { failed.yield() }
                if case .synced = event {
                    synced.yield()
                    await reported.pass()
                }
            },
            onPushFetched: { _, _ in }
        )
        TemporaryFolders.atEnd { await Self.stop(link, releasing: reported) }
        await link.start()
        for _ in 0..<2 {
            _ = try await failures.next()
            await link.retryNow()
        }
        _ = try await syncs.next()
        let delay = await link.retryDelay()
        await reported.open()
        await link.stop()
        #expect(delay == PeerLink.retryDelays[0])
    }

    /// Releases an event callback before waiting for its link to stop.
    /// - Parameters:
    ///   - link: The link to stop.
    ///   - checkpoint: The callback's checkpoint.
    private static func stop(_ link: PeerLink, releasing checkpoint: Checkpoint) async {
        await checkpoint.open()
        await link.stop()
    }

}

/// Counts address resolutions so the first few can be made to fail.
private actor ResolutionCounter {
    private var count = 0

    /// Records one more resolution.
    /// - Returns: How many have been asked for, this one included.
    func next() -> Int {
        count += 1
        return count
    }
}

/// A history whose disk operations fail, even though its transport is healthy.
private struct UnreadableHistoryStore: HistoryStoring {
    struct Failure: Error {}
    private let merging: ProbeStore?

    /// Selects whether metadata merges commit before payload reads fail.
    /// - Parameter merging: A backing merge store, or nil to fail the merge itself.
    init(merging: ProbeStore? = nil) {
        self.merging = merging
    }

    /// Fails a read for the supplied cursor instead of returning an index.
    /// - Parameter cursor: The requested lower date bound.
    /// - Throws: The simulated disk failure.
    func syncIndex(since cursor: Date?) throws -> [SyncClipMeta] { throw Failure() }

    /// Commits the supplied metadata when configured, otherwise fails the merge.
    /// - Parameters:
    ///   - items: Offered rows.
    ///   - tombstones: Offered deletions.
    ///   - receivedAt: The merge clock.
    /// - Returns: The committed metadata actions and previous index.
    /// - Throws: The simulated disk failure when metadata merging is unavailable.
    func mergeRemote(
        items: [SyncClipMeta], tombstones: [Tombstone], receivedAt: Date
    ) async throws -> (localItems: [SyncClipMeta], actions: [MergeAction]) {
        guard let merging else { throw Failure() }
        return try await merging.mergeRemote(items: items, tombstones: tombstones, receivedAt: receivedAt)
    }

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
