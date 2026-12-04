import Foundation
import SkrepkaSync

/// The timestamp a local copy persists and advertises to peers.
enum CaptureTimestamp {
    /// Returns the copy's time unless a live deletion would suppress it.
    ///
    /// The comparison uses the wire's millisecond precision, so the copy
    /// stays newer than the tombstone even after a sync round trip. Expiry is
    /// measured against `now`, independent of the copy's timestamp.
    static func createdAt(_ copiedAt: Date, after tombstone: Tombstone?, now: Date) -> Date {
        guard let tombstone, !tombstone.isExpired(at: now),
            WireTimestamp(copiedAt) <= WireTimestamp(tombstone.deletedAt)
        else { return copiedAt }
        return tombstone.deletedAt.addingTimeInterval(0.001)
    }
}
