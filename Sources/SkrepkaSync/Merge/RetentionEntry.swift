import Foundation

/// The identity, copy time and pin state needed to apply local history limits.
public struct RetentionEntry<ID: Hashable> {
    public let id: ID
    public let createdAt: Date
    public let isPinned: Bool
    public let pinnedAt: Date?

    /// Creates a row's input to the shared retention rule.
    /// - Parameters:
    ///   - id: The row identity to return when it exceeds a limit.
    ///   - createdAt: The most recent copy time.
    ///   - isPinned: Whether the row is exempt from retention.
    ///   - pinnedAt: The last pin change, or nil when no change is recorded.
    public init(id: ID, createdAt: Date, isPinned: Bool, pinnedAt: Date?) {
        self.id = id
        self.createdAt = createdAt
        self.isPinned = isPinned
        self.pinnedAt = pinnedAt
    }
}
