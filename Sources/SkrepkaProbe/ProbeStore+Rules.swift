import Foundation
import SkrepkaSync

/// What ``ProbeStore`` keeps once `HistoryRules` has decided. Nothing here
/// saves.
extension ProbeStore {
    /// Applies this probe's retention limits without sending deletions to peers.
    /// - Parameters:
    ///   - maximumItems: The unpinned count limit, or nil.
    ///   - maximumAge: The unpinned age limit in seconds, or nil.
    public func setRetention(maximumItems: Int?, maximumAge: TimeInterval?) throws {
        self.maximumItems = maximumItems
        self.maximumAge = maximumAge
        perform(retentionPlan([], now: Date()))
        try persist()
    }

    /// Constrains actions to this probe's retention limits.
    /// - Parameters:
    ///   - actions: The history writes.
    ///   - now: The retention clock.
    /// - Returns: The writes worth keeping locally.
    func retentionPlan(_ actions: [MergeAction], now: Date) -> [MergeAction] {
        HistoryRules.retaining(
            actions,
            clips: contents.items.mapValues { ClipState($0.meta) },
            tombstones: contents.tombstones,
            maximumItems: maximumItems,
            maximumAge: maximumAge,
            now: now)
    }

    /// Writes what the actions come to.
    func perform(_ actions: [MergeAction]) {
        let writes = HistoryRules.writes(
            for: actions,
            clips: contents.items.mapValues { ClipState($0.meta) },
            tombstones: contents.tombstones,
            localDeviceID: nil,
            now: Date()
        )
        for write in writes {
            switch write {
            case .insert(let meta): contents.items[meta.contentHash] = Entry(meta: meta, payloads: [:])
            case .update(let contentHash, let clip): rewrite(contentHash, to: clip)
            case .delete(let contentHash): contents.items[contentHash] = nil
            case .recordTombstone(let tombstone): contents.tombstones[tombstone.contentHash] = tombstone
            case .dropTombstone(let contentHash): contents.tombstones[contentHash] = nil
            }
        }
    }

    /// Keeps the row `clip` describes, listing what it held and what `meta` adds.
    func store(_ clip: ClipState, for meta: SyncClipMeta, payloads: [String: Data]) {
        let listed = contents.items[meta.contentHash]?.meta.representations ?? []
        let new = meta.representations.filter { offered in
            !listed.contains { $0.key.canonical == offered.key.canonical }
        }
        contents.items[meta.contentHash] = Entry(
            meta: Self.rebuilt(meta, clip, representations: listed + new),
            payloads: payloads
        )
    }

    /// Rewrites a held row, keeping its bytes and what it lists.
    func rewrite(_ contentHash: String, to clip: ClipState) {
        guard var entry = contents.items[contentHash] else { return }
        entry.meta = Self.rebuilt(entry.meta, clip, representations: entry.meta.representations)
        contents.items[contentHash] = entry
    }

    /// The item as a peer is allowed to see it: only the representations this
    /// store actually holds bytes for.
    static func servable(_ entry: Entry) -> SyncClipMeta {
        rebuilt(
            entry.meta,
            ClipState(entry.meta),
            representations: entry.meta.representations.filter { entry.payloads[$0.key.canonical] != nil }
        )
    }

    static func canonical(_ payloads: [RepresentationKey: Data]) -> [String: Data] {
        Dictionary(payloads.map { ($0.key.canonical, $0.value) }) { first, _ in first }
    }

    /// `SyncClipMeta` is immutable by design, so every edit is a new value.
    private static func rebuilt(
        _ meta: SyncClipMeta,
        _ clip: ClipState,
        representations: [RepresentationDescriptor]
    ) -> SyncClipMeta {
        clip.meta(
            contentHash: meta.contentHash,
            representations: representations,
            localDeviceID: meta.originDeviceID
        )
    }
}
