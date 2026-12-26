import Foundation
import Testing

@testable import SkrepkaSync

/// Clear boundaries use the copy's original timestamp and tolerate clock rollback.
@Suite("Local copy clear boundary")
struct HistoryClearRulesTests {
    /// A future clear must not consume new copies after a wall clock rollback.
    @Test
    func rollbackAllowsCopies() {
        let now = Date(timeIntervalSince1970: 100)
        #expect(HistoryRules.admitsLocalCopy(createdAt: now, clearedAt: now.addingTimeInterval(60), now: now))
        #expect(HistoryRules.admitsLocalCopy(createdAt: now, clearedAt: nil, now: now))
        #expect(
            !HistoryRules.admitsLocalCopy(createdAt: now.addingTimeInterval(-1), clearedAt: now, now: now))
        #expect(HistoryRules.admitsLocalCopy(createdAt: now, clearedAt: now, now: now))
    }
}
