import Foundation

/// One write a store owes after ``HistoryRules/writes(for:clips:tombstones:localDeviceID:now:)``.
public enum HistoryWrite: Sendable, Hashable {
    /// Add a row for content the store does not hold, with no bytes yet.
    case insert(SyncClipMeta)
    case update(contentHash: String, to: ClipState)
    /// Remove the row. The plan carries any tombstone separately.
    case delete(contentHash: String)
    /// Store this record in place of any held for the same content.
    case recordTombstone(Tombstone)
    case dropTombstone(contentHash: String)
}

/// The rules every history store applies, whatever it stores rows in.
///
/// Pure, like ``MergeEngine``: a store looks up what it holds, asks here, and
/// writes the answer in one transaction. ``MergeEngine`` compares two
/// histories and plans; this decides what a plan, a copy or an offer may still
/// do to the rows held *now*, which may have changed since the plan was made.
///
/// Concealed content is never learned from a peer, never filled by one, and
/// never named in a tombstone. A tombstone carries the unsalted hash of what it
/// deletes to every paired device, which would let anyone holding one test a
/// guess at a secret.
public enum HistoryRules {
    // MARK: - Copies

    /// Whether a local copy was made after the last successful clear.
    /// - Parameters:
    ///   - createdAt: The time the clipboard was copied, before file preparation.
    ///   - clearedAt: The last clear in this store process, if any.
    ///   - now: The current wall clock, allowing copies after a clock rollback.
    /// - Returns: False only for a copy predating a clear that is not in the future.
    public static func admitsLocalCopy(createdAt: Date, clearedAt: Date?, now: Date) -> Bool {
        guard let clearedAt, clearedAt <= now else { return true }
        return createdAt >= clearedAt
    }

    /// The row after a copy made on this device.
    ///
    /// - Parameters:
    ///   - copy: the row this copy would make by itself.
    ///   - provenKind: the kind the copied files turned out to have, nil when
    ///     nothing could read them. A guess must not undo an earlier answer.
    ///   - held: the row already stored for this content.
    ///   - deletion: the tombstone stored for this content. The copy is dated
    ///     after a live one, or the next merge would delete it again.
    public static func copied(
        _ copy: ClipState,
        provenKind: String?,
        onto held: ClipState?,
        deletion: Tombstone?,
        now: Date
    ) -> ClipState {
        var clip = held ?? copy
        clip.createdAt = copy.createdAt
        if let deletion, deletion.covers(copy.createdAt, at: now) {
            clip.createdAt = deletion.deletedAt.addingTimeInterval(0.001)
        }
        clip.kind = provenKind ?? clip.kind
        clip.sourceBundleID = copy.sourceBundleID ?? clip.sourceBundleID
        clip.isConcealed = clip.isConcealed || copy.isConcealed
        clip.imageWidth = clip.imageWidth ?? copy.imageWidth
        clip.imageHeight = clip.imageHeight ?? copy.imageHeight
        if UniversalClipboardRelay.fileSystemKinds.contains(copy.kind), let files = copy.fileURLStrings {
            // Together: the text names the files.
            clip.fileURLStrings = files
            clip.text = copy.text
        }
        return clip
    }

    // MARK: - Offers

    /// Whether what a peer offers may add a row, or bytes to the one held.
    public static func admits(
        _ offer: SyncClipMeta,
        onto held: ClipState?,
        deletion: Tombstone?,
        now: Date
    ) -> Bool {
        !offer.isConcealed && held?.isConcealed != true
            && deletion?.covers(offer.createdAt, at: now) != true
    }

    /// The row after an admitted offer.
    ///
    /// - Parameter picture: the size of the picture in the bytes the row took
    ///   in, nil when they hold none. Bytes the row refused prove nothing about
    ///   it. The picture makes a lone file an image file, and gives a size to a
    ///   row that has none.
    public static func received(
        _ offer: SyncClipMeta,
        onto held: ClipState?,
        picture: (width: Int?, height: Int?)?
    ) -> ClipState {
        var clip = held ?? ClipState(offer)
        clip.createdAt = max(clip.createdAt, offer.createdAt)
        guard let picture, pictureKinds.contains(clip.kind), !clip.holdsSeveralFiles,
            (offer.fileCount ?? 0) <= 1
        else { return clip }
        if clip.kind == "file" { clip.kind = "imageFile" }
        clip.imageWidth = clip.imageWidth ?? picture.width
        clip.imageHeight = clip.imageHeight ?? picture.height
        return clip
    }

    /// `ClipKind` raw values of the rows a picture can describe. Rich text may
    /// carry one beside its text and is still text.
    private static let pictureKinds: Set<String> = ["file", "imageFile", "image"]

    // MARK: - Deletions

    /// The record peers need of a deletion made on this device, or nil when
    /// the content was concealed.
    ///
    /// Dated no earlier than the row, whose time may come from a peer with a
    /// faster clock and would otherwise outlive its own deletion.
    public static func tombstone(
        deleting contentHash: String,
        createdAt: Date,
        isConcealed: Bool,
        by deviceID: SyncDeviceID,
        now: Date
    ) -> Tombstone? {
        guard !isConcealed else { return nil }
        return Tombstone(contentHash: contentHash, deletedAt: max(now, createdAt), deviceID: deviceID)
    }

    // MARK: - Plans

    /// What applying `actions` writes, in order, given what is held for the
    /// content they name.
    ///
    /// Every guard is against a plan made before the rows last changed, and an
    /// action with nothing left to do writes nothing, so a plan can be applied
    /// twice.
    ///
    /// - Parameters:
    ///   - clips: the rows held, by content hash; see ``MergeAction/clipHash``.
    ///   - tombstones: likewise; see ``MergeAction/tombstoneHash``.
    public static func writes(
        for actions: some Sequence<MergeAction>,
        clips: [String: ClipState],
        tombstones: [String: Tombstone],
        localDeviceID: SyncDeviceID?,
        now: Date
    ) -> [HistoryWrite] {
        var held = Holdings(clips: clips, tombstones: tombstones, localDeviceID: localDeviceID, now: now)
        return actions.compactMap { action in
            guard let write = held.write(for: action) else { return nil }
            held.apply(write)
            return write
        }
    }
}

/// What a store holds partway through a plan, so an action sees the writes
/// before it.
private struct Holdings {
    var clips: [String: ClipState]
    var tombstones: [String: Tombstone]
    let localDeviceID: SyncDeviceID?
    let now: Date

    /// Resolves an action against current holdings.
    /// - Parameter action: The proposed change.
    /// - Returns: A necessary write, or nil.
    func write(for action: MergeAction) -> HistoryWrite? {
        switch action {
        case .insert(let meta): insert(meta)
        case .bumpCreatedAt(let contentHash, let date): bump(contentHash, to: date)
        case .applyPin(let contentHash, let register): pin(contentHash, register)
        case .deleteLocally(let contentHash): delete(contentHash)
        case .evictLocally(let hash, let date):
            clips[hash].flatMap { !$0.isPinned && $0.createdAt <= date ? .delete(contentHash: hash) : nil }
        case .recordTombstone(let tombstone): record(tombstone)
        case .dropTombstone(let contentHash): drop(contentHash)
        }
    }

    mutating func apply(_ write: HistoryWrite) {
        switch write {
        case .insert(let meta): clips[meta.contentHash] = ClipState(meta)
        case .update(let contentHash, let clip): clips[contentHash] = clip
        case .delete(let contentHash): clips[contentHash] = nil
        case .recordTombstone(let tombstone): tombstones[tombstone.contentHash] = tombstone
        case .dropTombstone(let contentHash): tombstones[contentHash] = nil
        }
    }

    private func insert(_ meta: SyncClipMeta) -> HistoryWrite? {
        guard clips[meta.contentHash] == nil,
            HistoryRules.admits(meta, onto: nil, deletion: tombstones[meta.contentHash], now: now)
        else { return nil }
        return .insert(meta)
    }

    private func bump(_ contentHash: String, to date: Date) -> HistoryWrite? {
        guard var clip = clips[contentHash], clip.createdAt < date else { return nil }
        clip.createdAt = date
        return .update(contentHash: contentHash, to: clip)
    }

    /// Adopts the register whole. Keeping the old author or time would have the
    /// next merge compute the same action again.
    private func pin(_ contentHash: String, _ register: LWWRegister<Bool>) -> HistoryWrite? {
        guard let held = clips[contentHash] else { return nil }
        if held.pinnedAt != nil {
            let current = held.pin(writtenBy: localDeviceID ?? register.deviceID)
            guard current.merged(with: register) == register else { return nil }
        }
        var clip = held
        clip.isPinned = register.value
        clip.pinnedAt = register.timestamp
        clip.pinnedBy = register.deviceID.hex
        return clip == held ? nil : .update(contentHash: contentHash, to: clip)
    }

    /// Spares a row copied again after the deletion the plan saw.
    private func delete(_ contentHash: String) -> HistoryWrite? {
        guard let clip = clips[contentHash] else { return nil }
        if let deletion = tombstones[contentHash], !deletion.covers(clip.createdAt, at: now) { return nil }
        return .delete(contentHash: contentHash)
    }

    private func record(_ tombstone: Tombstone) -> HistoryWrite? {
        let held = tombstones[tombstone.contentHash]
        let merged = held?.merged(with: tombstone) ?? tombstone
        return merged == held ? nil : .recordTombstone(merged)
    }

    private func drop(_ contentHash: String) -> HistoryWrite? {
        guard let held = tombstones[contentHash], held.isExpired(at: now) else { return nil }
        return .dropTombstone(contentHash: contentHash)
    }
}

extension MergeAction {
    /// The content whose row decides what this action writes.
    public var clipHash: String? {
        switch self {
        case .insert(let meta): meta.contentHash
        case .bumpCreatedAt(let contentHash, _), .applyPin(let contentHash, _),
            .deleteLocally(let contentHash), .evictLocally(let contentHash, _):
            contentHash
        case .recordTombstone, .dropTombstone: nil
        }
    }

    /// The content whose tombstone decides what this action writes.
    public var tombstoneHash: String? {
        switch self {
        case .insert(let meta): meta.contentHash
        case .recordTombstone(let tombstone): tombstone.contentHash
        case .deleteLocally(let contentHash), .dropTombstone(let contentHash): contentHash
        case .bumpCreatedAt, .applyPin, .evictLocally: nil
        }
    }
}
