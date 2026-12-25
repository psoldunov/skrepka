import Foundation

extension HistoryRules {
    /// Removes offers that would immediately exceed local retention, without tombstones.
    /// - Parameters:
    ///   - actions: The merge plan to constrain.
    ///   - clips: Every local row, including concealed rows.
    ///   - tombstones: Local deletions that may still suppress an offer.
    ///   - maximumItems: The unpinned item cap, or nil.
    ///   - maximumAge: The unpinned age cap in seconds, or nil.
    ///   - now: The retention clock.
    /// - Returns: The retained plan and local removals, before any bytes are fetched.
    public static func retaining(
        _ actions: [MergeAction],
        clips: [String: ClipState],
        tombstones: [String: Tombstone] = [:],
        maximumItems: Int?,
        maximumAge: TimeInterval?,
        now: Date
    ) -> [MergeAction] {
        guard maximumItems != nil || maximumAge != nil else { return actions }
        let projected = projectedClips(actions, clips: clips, tombstones: tombstones, now: now)
        let removed = idsToEvict(
            from: projected.sorted { $0.key < $1.key }.map {
                (id: $0.key, createdAt: $0.value.createdAt, isPinned: $0.value.isPinned)
            },
            maximumItems: maximumItems,
            maximumAge: maximumAge,
            now: now)
        let kept = actions.filter { action in
            switch action {
            case .insert(let meta): !removed.contains(meta.contentHash)
            default: true
            }
        }
        return kept
            + removed.intersection(clips.keys).sorted().compactMap { hash in
                projected[hash].map { .evictLocally(contentHash: hash, through: $0.createdAt) }
            }
    }

    /// Checks whether an incoming row survives local retention.
    /// - Parameters:
    ///   - meta: The offered row.
    ///   - clips: Every local row.
    ///   - maximumItems: The unpinned count limit, or nil.
    ///   - maximumAge: The unpinned age limit in seconds, or nil.
    ///   - now: The retention clock.
    /// - Returns: Whether storing the offer is useful locally.
    public static func retains(
        _ meta: SyncClipMeta,
        clips: [String: ClipState],
        maximumItems: Int?,
        maximumAge: TimeInterval?,
        now: Date
    ) -> Bool {
        guard maximumItems != nil || maximumAge != nil else { return true }
        let incoming = received(meta, onto: clips[meta.contentHash], picture: nil)
        let projected = clips.merging([meta.contentHash: incoming]) { _, new in new }
        return !idsToEvict(
            from: projected.sorted { $0.key < $1.key }.map {
                (id: $0.key, createdAt: $0.value.createdAt, isPinned: $0.value.isPinned)
            },
            maximumItems: maximumItems,
            maximumAge: maximumAge,
            now: now
        ).contains(meta.contentHash)
    }

    /// Selects unpinned rows beyond the local age or count limit.
    /// - Parameters:
    ///   - entries: Row identities, copy times and pin states.
    ///   - maximumItems: The unpinned count limit, or nil.
    ///   - maximumAge: The unpinned age limit in seconds, or nil.
    ///   - now: The retention clock.
    /// - Returns: Identities to remove locally, without tombstones.
    public static func idsToEvict<ID: Hashable>(
        from entries: [(id: ID, createdAt: Date, isPinned: Bool)],
        maximumItems: Int?,
        maximumAge: TimeInterval?,
        now: Date
    ) -> Set<ID> {
        let unpinned = entries.filter { !$0.isPinned }.sorted { $0.createdAt > $1.createdAt }
        let old =
            maximumAge.map { age in
                unpinned.filter { $0.createdAt < now.addingTimeInterval(-age) }.map(\.id)
            } ?? []
        let overflow = maximumItems.map { unpinned.dropFirst(max(0, $0)).map(\.id) } ?? []
        return Set(old + overflow)
    }

    /// Projects row writes for retention without changing the store.
    /// - Parameters:
    ///   - actions: The merge actions.
    ///   - clips: Local rows before the merge.
    ///   - tombstones: The local deletion records.
    ///   - now: The merge clock.
    /// - Returns: Row states after the plan.
    private static func projectedClips(
        _ actions: [MergeAction], clips: [String: ClipState], tombstones: [String: Tombstone], now: Date
    ) -> [String: ClipState] {
        var result = clips
        let planned = writes(for: actions, clips: clips, tombstones: tombstones, localDeviceID: nil, now: now)
        for write in planned {
            switch write {
            case .insert(let meta): result[meta.contentHash] = ClipState(meta)
            case .update(let hash, let clip): result[hash] = clip
            case .delete(let hash): result[hash] = nil
            case .recordTombstone, .dropTombstone: break
            }
        }
        return result
    }
}
