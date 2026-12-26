import Foundation
import SkrepkaIPC
import Testing

@testable import SkrepkaLinuxUI

/// Opening the picker re-reads a history whose last read failed.
///
/// The history is otherwise re-read only on `HistoryChanged`. At login the
/// app's first prefetch could fail — the daemon still coming up — and the
/// picker then painted an empty list, as if there were no history, until
/// something was copied.
@Suite("Picker: retrying a failed read when it opens", .timeLimit(.minutes(1)))
struct PickerLinkRetryTests {
    @Test("a history that failed to load is read again when the picker opens")
    func aFailedReadIsRetriedOnOpening() async throws {
        let daemon = FlakyHistoryDaemon(failing: 1)
        let (events, report) = Self.listEvents()
        var next = events.makeAsyncIterator()
        let link = PickerLink(connect: { daemon }, report: report)
        await link.start(retryingAfter: .seconds(60))

        let first = try #require(await next.next())
        guard case .unreachable = first else {
            Issue.record("expected the first read to fail, got \(first)")
            return
        }

        link.opened()

        let second = try #require(await next.next())
        guard case .history(let page) = second else {
            Issue.record("expected the list on opening, got \(second)")
            return
        }
        #expect(page.clips.map(\.contentHash) == [FlakyHistoryDaemon.clip.contentHash])
        #expect(await daemon.historyCalls == 2)
        await link.shutdown()
    }

    @Test("a history that loaded is not read again just because the picker opened")
    func aGoodReadIsNotRepeated() async throws {
        let daemon = FlakyHistoryDaemon(failing: 0)
        let (events, report) = Self.listEvents()
        var next = events.makeAsyncIterator()
        let link = PickerLink(connect: { daemon }, report: report)
        await link.start(retryingAfter: .seconds(60))
        _ = try #require(await next.next())

        link.opened()
        // A refresh queued behind the opening is the sync point: once its
        // answer is in, the opening has been handled too.
        link.refresh()
        _ = try #require(await next.next())

        #expect(await daemon.historyCalls == 2)
        await link.shutdown()
    }

    @Test("a search that failed does not make opening the picker re-read the history")
    func aFailedSearchLeavesTheHistoryAlone() async throws {
        let daemon = FlakyHistoryDaemon(failing: 0, failingSearches: true)
        let (events, report) = Self.listEvents()
        var next = events.makeAsyncIterator()
        let link = PickerLink(connect: { daemon }, report: report)
        await link.start(retryingAfter: .seconds(60))
        _ = try #require(await next.next())
        link.search("hello")
        _ = try #require(await next.next())

        link.opened()
        // The sync point again: a refresh reads the history and re-runs the
        // open search, which fails, and both answers come after the opening's.
        link.refresh()
        _ = try #require(await next.next())
        _ = try #require(await next.next())

        #expect(await daemon.historyCalls == 2)
        await link.shutdown()
    }

    /// Verifies that signals received during a history read retain one final refresh.
    @Test("a burst of history changes leaves one final refresh waiting")
    func historyChangesAreCoalesced() async throws {
        let (drained, release) = AsyncStream<Void>.makeStream()
        let (reading, began) = AsyncStream<Void>.makeStream()
        let burst = HistoryBurst(release: release, reading: reading)
        let daemon = FlakyHistoryDaemon(
            failing: 0,
            beforeHistory: { call in
                if call == 1 {
                    began.yield(())
                    began.finish()
                    for await _ in drained { break }
                }
            },
            changes: { AsyncStream(unfolding: { await burst.next() }) }
        )
        let (events, report) = Self.listEvents()
        var next = events.makeAsyncIterator()
        let link = PickerLink(connect: { daemon }, report: report)
        await link.start(retryingAfter: .seconds(60))
        _ = try #require(await next.next())
        await link.shutdown()
        #expect(await daemon.historyCalls == 2)
    }

    /// Verifies that a replacement subscription reloads history without a clipboard change.
    @Test("resubscribing after daemon return refreshes history without another copy")
    func daemonReturnRefreshesHistory() async throws {
        let (ready, subscribed) = AsyncStream<Void>.makeStream()
        let (lifetime, finish) = AsyncStream<Void>.makeStream()
        let subscriptions = HistorySubscriptions(ready: subscribed, lifetime: lifetime)
        let daemon = FlakyHistoryDaemon(failing: 0, changes: { await subscriptions.next() })
        let (events, report) = Self.listEvents()
        var next = events.makeAsyncIterator()
        let link = PickerLink(connect: { daemon }, report: report)
        await link.start(retryingAfter: .milliseconds(1))
        _ = try #require(await next.next())
        for await _ in ready { break }
        link.refresh()
        await link.shutdown()
        finish.finish()
        #expect(await daemon.historyCalls == 3)
    }

    /// The list events a link reports, in order, and the `report` that feeds
    /// them. Settings, previews and transfer progress are dropped: they are
    /// not what these tests are about.
    static func listEvents() -> (AsyncStream<PickerEvent>, PickerLink.Report) {
        let (stream, sink) = AsyncStream<PickerEvent>.makeStream()
        return (
            stream,
            { event in
                switch event {
                case .history, .unreachable: sink.yield(event)
                case .results, .preview, .settings, .copied, .failed, .transfers: break
                }
            }
        )
    }
}

/// A daemon whose first `History` calls time out, as the calls that activated
/// the daemon at login did, and which answers one entry after that. Its
/// searches find nothing, or time out too.
actor FlakyHistoryDaemon: PickerDaemon {
    static let clip = ClipDocument(
        contentHash: "abc123",
        preview: "hello",
        kind: "text",
        isPinned: false,
        createdAt: Date(timeIntervalSince1970: 0),
        byteCount: 5,
        representations: ["public.utf8-plain-text"]
    )

    private var failuresLeft: Int
    private let failingSearches: Bool
    private(set) var historyCalls = 0
    private let beforeHistory: @Sendable (Int) async -> Void
    private let changes: @Sendable () async -> AsyncStream<Void>

    /// Configures failures, a read barrier and the history signal source.
    /// - Parameters:
    ///   - failures: Number of history reads that fail.
    ///   - failingSearches: Whether searches fail.
    ///   - beforeHistory: Barrier called with the history read number.
    ///   - changes: Supplies the signal subscription.
    init(
        failing failures: Int,
        failingSearches: Bool = false,
        beforeHistory: @escaping @Sendable (Int) async -> Void = { _ in },
        changes: @escaping @Sendable () async -> AsyncStream<Void> = { AsyncStream { $0.finish() } }
    ) {
        failuresLeft = failures
        self.failingSearches = failingSearches
        self.beforeHistory = beforeHistory
        self.changes = changes
    }

    /// Returns the fixture page after the configured number of timeouts.
    func history(limit: UInt32) async throws -> HistoryDocument {
        historyCalls += 1
        await beforeHistory(historyCalls)
        guard failuresLeft == 0 else {
            failuresLeft -= 1
            throw IPCError.timedOut(member: SkrepkaInterface.Member.history.name, after: .seconds(10))
        }
        return HistoryDocument(clips: [Self.clip], total: 1)
    }

    /// Returns an empty page or times out when search failures are enabled.
    func search(_ query: String, limit: UInt32) async throws -> HistoryDocument {
        guard !failingSearches else {
            throw IPCError.timedOut(member: SkrepkaInterface.Member.search.name, after: .seconds(10))
        }
        return HistoryDocument(clips: [], total: 0)
    }

    func copy(_ selector: ClipSelector, style: CopyStyle) async throws -> ActionDocument {
        .succeeded()
    }

    func setPinned(_ selector: ClipSelector, _ pinned: Bool) async throws -> ActionDocument {
        .succeeded()
    }

    func delete(_ selector: ClipSelector) async throws -> ActionDocument {
        .succeeded()
    }

    /// Reports an absent preview reply for every selector and byte limit.
    func preview(_ selector: ClipSelector, maxBytes: UInt32) async throws -> PreviewDocument {
        throw IPCError.noReply(member: SkrepkaInterface.Member.preview.name)
    }

    /// Supplies the configured history signal stream.
    /// - Returns: The stream for this subscription.
    func historyChanges() async throws -> AsyncStream<Void> {
        await changes()
    }
}

/// Emits a complete signal burst before releasing the first history read.
private actor HistoryBurst {
    private var remaining = 100
    private let release: AsyncStream<Void>.Continuation
    private let reading: AsyncStream<Void>

    /// Holds the read barrier to release after the burst is consumed.
    /// - Parameters:
    ///   - release: Continuation that unblocks the history read.
    ///   - reading: Notification that the first history read has begun.
    init(release: AsyncStream<Void>.Continuation, reading: AsyncStream<Void>) {
        self.release = release
        self.reading = reading
    }

    /// Produces the next change, or releases the read when all changes were consumed.
    /// - Returns: One change until the burst ends.
    func next() async -> Void? {
        if remaining == 100 { for await _ in reading { break } }
        guard remaining > 0 else {
            release.yield(())
            release.finish()
            return nil
        }
        remaining -= 1
        return ()
    }
}

/// Ends the first subscription and keeps the returned daemon's subscription alive.
private actor HistorySubscriptions {
    private var count = 0
    private let ready: AsyncStream<Void>.Continuation
    private let lifetime: AsyncStream<Void>

    /// Configures the subscription readiness signal and connection lifetime.
    /// - Parameters:
    ///   - ready: Reports that the second subscription is being consumed.
    ///   - lifetime: Keeps that subscription alive until shutdown.
    init(ready: AsyncStream<Void>.Continuation, lifetime: AsyncStream<Void>) {
        self.ready = ready
        self.lifetime = lifetime
    }

    /// Supplies a disconnected stream, followed by a live replacement.
    /// - Returns: The next daemon's history subscription.
    func next() -> AsyncStream<Void> {
        count += 1
        guard count > 1 else { return AsyncStream { $0.finish() } }
        let ready = ready
        let lifetime = lifetime
        return AsyncStream(unfolding: {
            ready.yield(())
            ready.finish()
            for await _ in lifetime { break }
            return nil
        })
    }
}
