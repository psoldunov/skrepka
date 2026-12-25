import Foundation
import SkrepkaRules

/// How much history to keep. Pinned entries are exempt from both limits.
public struct RetentionPolicy: Sendable, Hashable, Codable {
    /// Maximum unpinned entries, or nil for no count limit.
    public let maximumItems: Int?
    /// Maximum age of an unpinned entry, or nil for no age limit.
    public let maximumAge: TimeInterval?

    public static let `default` = RetentionPolicy(
        maximumItems: SettingLimit.items.defaultValue,
        maximumAgeDays: SettingLimit.ageDays.defaultValue
    )
    public static let unlimited = RetentionPolicy(maximumItems: nil, maximumAge: nil)

    public init(maximumItems: Int?, maximumAge: TimeInterval?) {
        self.maximumItems = maximumItems
        self.maximumAge = maximumAge
    }

    /// The policy two stored settings ask for, where 0 is "no limit".
    public init(maximumItems: Int, maximumAgeDays: Int) {
        self.init(
            maximumItems: maximumItems == 0 ? nil : maximumItems,
            maximumAge: maximumAgeDays == 0 ? nil : TimeInterval(maximumAgeDays) * 24 * 60 * 60
        )
    }

    /// Ids to evict, given entries ordered newest first.
    ///
    /// Pure so eviction is testable without a store.
    public func idsToEvict(from entries: [ClipSummary], now: Date = Date()) -> Set<UUID> {
        let unpinned = entries.filter { !$0.isPinned }
        var doomed: Set<UUID> = []

        if let maximumAge {
            let cutoff = now.addingTimeInterval(-maximumAge)
            doomed.formUnion(unpinned.filter { $0.createdAt < cutoff }.map(\.id))
        }
        if let maximumItems, unpinned.count > maximumItems {
            let sorted = unpinned.sorted { $0.createdAt > $1.createdAt }
            doomed.formUnion(sorted.dropFirst(maximumItems).map(\.id))
        }
        return doomed
    }

    /// Calls `sweep` now and then every hour, on the caller's actor, until the
    /// task is cancelled.
    ///
    /// Otherwise the policy runs only when something is copied, and an age limit
    /// on a machine nobody copies on would never age anything out.
    public nonisolated(nonsending) static func keepSweeping(
        _ sweep: nonisolated(nonsending) () async -> Void
    ) async {
        while !Task.isCancelled {
            await sweep()
            // Throws only when cancelled, which the loop's condition then sees.
            try? await Task.sleep(for: .seconds(60 * 60))
        }
    }
}
