import Foundation
import SkrepkaCore
import SkrepkaIPC
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon

@Suite("Committed history notifications", .temporaryFolders, .timeLimit(.minutes(1)))
struct HistoryChangesTests {
    /// A client hears the first store change immediately and the final state after a burst.
    @Test("Store writes are coalesced with leading and trailing notifications")
    func coalescesStoreWrites() async throws {
        let daemon = try Daemon(options: DaemonSettingsMemberTests.options(), environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        let changes = await daemon.historyChanges()
        let store = await daemon.store
        let started = Date()
        let listener = Task {
            var heard: [Date] = []
            for await _ in changes { heard.append(Date()) }
            return heard
        }
        #expect(await store.capture(DaemonSettingsMemberTests.item("first", age: 0)))
        try await Task.sleep(for: .milliseconds(50))
        for index in 0..<100 {
            #expect(await store.capture(DaemonSettingsMemberTests.item("burst \(index)", age: 0)))
        }
        let finished = Date()
        try await Task.sleep(for: .milliseconds(800))
        listener.cancel()
        let heard = await listener.value
        #expect(try #require(heard.first).timeIntervalSince(started) < 0.2)
        #expect(try #require(heard.last) >= finished)
        #expect((2...5).contains(heard.count))
        for (first, second) in zip(heard, heard.dropFirst()) {
            #expect(second.timeIntervalSince(first) >= 0.2)
        }
        #expect(try await store.summaries().count == 101)
        await daemon.stop()
    }
}
