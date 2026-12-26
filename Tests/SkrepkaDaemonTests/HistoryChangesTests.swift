import Foundation
import SkrepkaCore
import SkrepkaIPC
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon

@Suite("Committed history notifications", .temporaryFolders, .timeLimit(.minutes(1)))
struct HistoryChangesTests {
    /// Verifies immediate invalidation, elapsed-time throttling and a complete trailing read.
    /// The count allows a leading signal and one trailing interval beyond the write duration.
    /// - Throws: Store setup, history reads or task sleep failures.
    @Test("Store writes are coalesced with leading and trailing notifications")
    func coalescesStoreWrites() async throws {
        let daemon = try Daemon(options: DaemonSettingsMemberTests.options(), environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        let changes = await daemon.historyChanges()
        let store = await daemon.store
        let started = ContinuousClock.now
        let listener = Task {
            var heard: [(time: ContinuousClock.Instant, texts: Set<String>)] = []
            for await _ in changes {
                let time = ContinuousClock.now
                let texts = Set(try await store.summaries().map(\.text))
                heard.append((time, texts))
            }
            return heard
        }
        #expect(await store.capture(DaemonSettingsMemberTests.item("first", age: 0)))
        try await Task.sleep(for: .milliseconds(50))
        for index in 0..<100 {
            #expect(await store.capture(DaemonSettingsMemberTests.item("burst \(index)", age: 0)))
        }
        let finished = ContinuousClock.now
        try await Task.sleep(for: .milliseconds(800))
        listener.cancel()
        let heard = try await listener.value
        #expect(started.duration(to: try #require(heard.first).time) < .milliseconds(200))
        let last = try #require(heard.last)
        #expect(last.time >= finished)
        let elapsed = started.duration(to: finished)
        let intervals = elapsed / .milliseconds(250)
        #expect(heard.count >= 2)
        #expect(Double(heard.count) <= intervals.rounded(.down) + 2)
        let expected = Set(["first"] + (0..<100).map { "burst \($0)" })
        #expect(last.texts == expected)
        for (first, second) in zip(heard, heard.dropFirst()) {
            #expect(first.time.duration(to: second.time) >= .milliseconds(200))
        }
        await daemon.stop()
    }
}
