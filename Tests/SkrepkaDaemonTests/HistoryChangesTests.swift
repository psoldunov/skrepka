import Foundation
import SkrepkaCore
import SkrepkaIPC
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon

@Suite("Committed history notifications", .temporaryFolders, .timeLimit(.minutes(1)))
struct HistoryChangesTests {
    /// Verifies elapsed-time throttling and a complete trailing read.
    /// The count allows a leading signal and one trailing interval beyond the time
    /// taken to hear the complete list.
    /// The count and the complete final read are what prove throttling and the trailing
    /// signal: arrival times are the listener's, which a loaded machine delays.
    /// The burst starts once the leading signal has been read. A watchdog ends the
    /// listener, and so the reads, if either phase takes longer than thirty seconds.
    /// - Throws: Store setup or history read failures.
    @Test("Store writes are coalesced with leading and trailing notifications")
    func coalescesStoreWrites() async throws {
        let daemon = try Daemon(options: DaemonSettingsMemberTests.options(), environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        let changes = await daemon.historyChanges()
        let store = await daemon.store
        let started = ContinuousClock.now
        let (reads, sink) = AsyncStream<Set<String>>.makeStream()
        let listener = Task {
            defer { sink.finish() }
            for await _ in changes {
                sink.yield(Set(try await store.summaries().map(\.text)))
            }
        }
        let leadingDeadline = deadline(for: listener)
        defer {
            leadingDeadline.cancel()
            listener.cancel()
        }
        var heard = reads.makeAsyncIterator()
        #expect(await store.capture(DaemonHistoryTests.item("first", createdAt: Date())))
        var last = try #require(await heard.next())
        leadingDeadline.cancel()
        let trailingDeadline = deadline(for: listener)
        defer { trailingDeadline.cancel() }
        var count = 1
        for index in 0..<100 {
            #expect(await store.capture(DaemonHistoryTests.item("burst \(index)", createdAt: Date())))
        }
        let expected = Set(["first"] + (0..<100).map { "burst \($0)" })
        while last != expected {
            last = try #require(await heard.next())
            count += 1
        }
        let intervals = started.duration(to: .now) / .milliseconds(250)
        #expect(count >= 2)
        #expect(Double(count) <= intervals.rounded(.down) + 2)
        await daemon.stop()
        try await listener.value
    }

    /// Bounds one notification phase and cancels its listener if it expires.
    /// - Parameter listener: The task forwarding committed history notifications.
    /// - Returns: A watchdog to cancel when the phase completes.
    private func deadline(for listener: Task<Void, any Error>) -> Task<Void, any Error> {
        Task {
            try await Task.sleep(for: .seconds(30))
            listener.cancel()
        }
    }

}
