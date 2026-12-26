import Foundation
import SkrepkaCore
import SkrepkaIPC
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon

@Suite("Committed history notifications", .temporaryFolders, .timeLimit(.minutes(1)))
struct HistoryChangesTests {
    /// Verifies elapsed-time throttling and a complete trailing read.
    /// The count allows a leading signal and one trailing interval beyond the write duration.
    /// The count and the complete final read are what prove throttling and the trailing
    /// signal: arrival times are the listener's, which a loaded machine delays.
    /// - Throws: Store setup, history reads or task sleep failures.
    @Test("Store writes are coalesced with leading and trailing notifications")
    func coalescesStoreWrites() async throws {
        let daemon = try Daemon(options: DaemonSettingsMemberTests.options(), environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        let changes = await daemon.historyChanges()
        let store = await daemon.store
        let started = ContinuousClock.now
        let listener = Task {
            var heard: [Set<String>] = []
            for await _ in changes {
                let texts = Set(try await store.summaries().map(\.text))
                heard.append(texts)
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
        let last = try #require(heard.last)
        let elapsed = started.duration(to: finished)
        let intervals = elapsed / .milliseconds(250)
        #expect(heard.count >= 2)
        #expect(Double(heard.count) <= intervals.rounded(.down) + 2)
        let expected = Set(["first"] + (0..<100).map { "burst \($0)" })
        #expect(last == expected)
        await daemon.stop()
    }
}
