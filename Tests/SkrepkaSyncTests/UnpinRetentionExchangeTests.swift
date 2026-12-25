import Foundation
import Testing

@testable import SkrepkaSync

@Suite("Unpin retention exchange")
struct UnpinRetentionExchangeTests {
    /// Verifies that a new unpin survives retention and converges without changing copy times.
    @Test("A recent unpin survives age and count limits and reaches both stores")
    func recentUnpinConverges() async throws {
        let now = Date()
        let hash = String(repeating: "a", count: 64)
        let pinned = SyncClipMeta(
            contentHash: hash,
            kind: "text",
            preview: "old pinned copy",
            createdAt: now.addingTimeInterval(-7200),
            isPinned: LWWRegister(
                value: true,
                timestamp: now.addingTimeInterval(-3600),
                deviceID: SyncFixtures.deviceA),
            originDeviceID: SyncFixtures.deviceA)
        let newer = SyncClipMeta(
            contentHash: String(repeating: "b", count: 64),
            kind: "text",
            preview: "newer copy",
            createdAt: now.addingTimeInterval(-10),
            isPinned: .neverPinned(on: SyncFixtures.deviceA),
            originDeviceID: SyncFixtures.deviceA)
        let first = FakeHistoryStore(items: [pinned, newer])
        let second = FakeHistoryStore(items: [pinned, newer])
        await first.applyRemote([
            .applyPin(
                contentHash: hash,
                register: LWWRegister(value: false, timestamp: now, deviceID: SyncFixtures.deviceA))
        ])
        await first.setRetention(maximumItems: 1, maximumAge: 60)
        await second.setRetention(maximumItems: 1, maximumAge: 60)
        for _ in 0..<2 {
            let firstIndex = await first.syncIndex(since: nil)
            let secondIndex = await second.syncIndex(since: nil)
            await first.mergeRemote(items: secondIndex, tombstones: [], receivedAt: now)
            await second.mergeRemote(items: firstIndex, tombstones: [], receivedAt: now)
        }
        let firstCopy = try #require(await first.syncIndex(since: nil).first { $0.contentHash == hash })
        let secondCopy = try #require(await second.syncIndex(since: nil).first { $0.contentHash == hash })
        #expect(!firstCopy.isPinned.value)
        #expect(!secondCopy.isPinned.value)
        #expect(firstCopy.createdAt == pinned.createdAt)
        #expect(secondCopy.createdAt == pinned.createdAt)
    }
}
