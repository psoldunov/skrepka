import Foundation

@testable import SkrepkaSync

/// A ``HistoryStoring`` backed by two dictionaries.
///
/// Exists because `SkrepkaSync` cannot import `SkrepkaCore` — the real store
/// does not build on Linux, and the loopback test is the same test on both
/// platforms. Applies merge plans faithfully enough for the phase's proof:
/// inserts, bumps, pins and deletions all land.
actor FakeHistoryStore: HistoryStoring {
    private(set) var payloadReads = 0
    private var maximumItems: Int?
    private var maximumAge: TimeInterval?
    private var items: [String: SyncClipMeta]
    private var deletions: [String: Tombstone]
    private var payloads: [String: [RepresentationKey: Data]]

    init(
        items: [SyncClipMeta] = [],
        tombstones: [Tombstone] = [],
        payloads: [String: [RepresentationKey: Data]] = [:]
    ) {
        self.items = Dictionary(uniqueKeysWithValues: items.map { ($0.contentHash, $0) })
        deletions = Dictionary(uniqueKeysWithValues: tombstones.map { ($0.contentHash, $0) })
        self.payloads = payloads
    }

    /// Sets retention limits and sweeps the held rows.
    /// - Parameters:
    ///   - maximumItems: The unpinned count limit, or nil.
    ///   - maximumAge: The unpinned age limit in seconds, or nil.
    func setRetention(maximumItems: Int?, maximumAge: TimeInterval?) {
        self.maximumItems = maximumItems
        self.maximumAge = maximumAge
        applyRemote([])
    }

    /// Constrains writes using the same retention rules as the real stores.
    /// - Parameters:
    ///   - actions: The proposed writes.
    ///   - now: The retention clock.
    /// - Returns: The retained writes and local removals.
    private func retentionPlan(_ actions: [MergeAction], now: Date) -> [MergeAction] {
        HistoryRules.retaining(
            actions,
            clips: items.mapValues(ClipState.init),
            tombstones: deletions,
            maximumItems: maximumItems,
            maximumAge: maximumAge,
            now: now)
    }

    /// Strictly after the cursor, which is what `HistoryStoring` states and
    /// what all three real engines do. This fake was inclusive until
    /// ``HistoryStoringContractTests`` ran the same assertion against it and the
    /// probe store — which is exactly what a shared suite is for.
    func syncIndex(since cursor: Date?) -> [SyncClipMeta] {
        items.values
            .filter { item in !item.isConcealed && (cursor.map { item.createdAt > $0 } ?? true) }
            .sorted { $0.contentHash < $1.contentHash }
    }

    func tombstones(since cursor: Date?) -> [Tombstone] {
        deletions.values
            .filter { tombstone in cursor.map { tombstone.deletedAt > $0 } ?? true }
            .sorted { $0.contentHash < $1.contentHash }
    }

    func recordTombstone(_ tombstone: Tombstone) {
        deletions[tombstone.contentHash] =
            deletions[tombstone.contentHash]?.merged(with: tombstone) ?? tombstone
    }

    /// Concealed content is filtered here as well as in ``syncIndex(since:)``.
    ///
    /// Both, because a `contentHash` names content without carrying it: a peer
    /// can ask for one it was never offered, and the real stores hash content
    /// unsalted, so a non-nil answer confirms a guess as well as serving it.
    /// `HistoryStoring` states the rule for every conformance, and a fake that
    /// broke it would let a test encode the wrong contract.
    func payload(for contentHash: String, key: RepresentationKey) -> Data? {
        payloadReads += 1
        guard items[contentHash]?.isConcealed != true else { return nil }
        return payloads[contentHash]?[key]
    }

    /// Bytes already held are kept. A peer can name content this device
    /// captured itself, so an offer that overwrote would let it substitute its
    /// own bytes under a hash that still matches the original — see
    /// ``HistoryStoring/capture(_:payloads:)``.
    /// - Parameters:
    ///   - meta: The offered row.
    ///   - newPayloads: Missing payload bytes to fill.
    /// Returns whether the fake accepted the peer version and its bytes.
    @discardableResult
    func capture(_ meta: SyncClipMeta, payloads newPayloads: [RepresentationKey: Data]) -> Bool {
        guard !meta.isConcealed else { return false }
        if let deletion = deletions[meta.contentHash], deletion.deletedAt >= meta.createdAt {
            guard deletion.isExpired(at: Date()) else { return false }
        }
        let isNew = items[meta.contentHash] == nil
        items[meta.contentHash] = items[meta.contentHash]?.combining(meta) ?? meta
        payloads[meta.contentHash, default: [:]].merge(newPayloads) { held, _ in held }
        if isNew { applyRemote([]) }
        return true
    }

    /// Plans and applies the peer's items and tombstones at `receivedAt` without leaving store isolation.
    /// - Parameters:
    ///   - items: The peer's offered rows.
    ///   - tombstones: The peer's deletions.
    ///   - receivedAt: The merge and retention clock.
    /// - Returns: The pre-merge index and actions for payload fetch planning.
    @discardableResult
    func mergeRemote(
        items: [SyncClipMeta], tombstones: [Tombstone], receivedAt: Date
    ) -> (localItems: [SyncClipMeta], actions: [MergeAction]) {
        let localItems = syncIndex(since: nil)
        let plan = MergeEngine.plan(
            MergeInput(
                localItems: localItems,
                localTombstones: self.tombstones(since: nil),
                remoteItems: items,
                remoteTombstones: tombstones,
                now: receivedAt
            )
        )
        let retained = retentionPlan(plan, now: receivedAt)
        for action in retained { apply(action) }
        return (localItems, retained)
    }

    /// Applies proposed writes under this test store's retention limits.
    /// - Parameter actions: The proposed history writes.
    func applyRemote(_ actions: [MergeAction]) {
        for action in retentionPlan(actions, now: Date()) {
            apply(action)
        }
    }

    private func apply(_ action: MergeAction) {
        switch action {
        case .insert(let meta):
            items[meta.contentHash] = items[meta.contentHash]?.combining(meta) ?? meta
        case .bumpCreatedAt(let contentHash, let date):
            items[contentHash] = items[contentHash].map { bumped($0, to: date) }
        case .applyPin(let contentHash, let register):
            items[contentHash] = items[contentHash].map { pinned($0, register) }
        case .deleteLocally(let contentHash), .evictLocally(let contentHash, _):
            items[contentHash] = nil
            payloads[contentHash] = nil
        case .recordTombstone(let tombstone):
            recordTombstone(tombstone)
        case .dropTombstone(let contentHash):
            // The graveyard is pruned, not merely ignored: a store that keeps
            // expired rows reads them back into every later merge only to
            // discard them again.
            deletions[contentHash] = nil
        }
    }

    private func bumped(_ meta: SyncClipMeta, to createdAt: Date) -> SyncClipMeta {
        rebuilt(meta, createdAt: createdAt, isPinned: meta.isPinned)
    }

    private func pinned(_ meta: SyncClipMeta, _ register: LWWRegister<Bool>) -> SyncClipMeta {
        rebuilt(meta, createdAt: meta.createdAt, isPinned: register)
    }

    private func rebuilt(
        _ meta: SyncClipMeta,
        createdAt: Date,
        isPinned: LWWRegister<Bool>
    ) -> SyncClipMeta {
        SyncClipMeta(
            contentHash: meta.contentHash,
            kind: meta.kind,
            preview: meta.preview,
            createdAt: createdAt,
            isPinned: isPinned,
            isConcealed: meta.isConcealed,
            imageWidth: meta.imageWidth,
            imageHeight: meta.imageHeight,
            sourceBundleID: meta.sourceBundleID,
            originDeviceID: meta.originDeviceID,
            representations: meta.representations
        )
    }
}
