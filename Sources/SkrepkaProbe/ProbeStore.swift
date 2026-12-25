import Foundation
import SkrepkaSync

/// A ``HistoryStoring`` backed by one JSON file.
///
/// The second conformance of that protocol outside a test, and the reason it is
/// worth having: a protocol with one implementation is a guess that compiles,
/// and every rule `HistoryStoring` states — concealed content filtered on *both*
/// paths, an idempotent merge plan, a nil payload as an ordinary answer — is a
/// rule this had to be written to satisfy rather than one the store it was
/// extracted from happened to satisfy already.
///
/// JSON on purpose. It is the format a person debugging a failed runbook step
/// can read with `cat`, and this store exists to make a failure legible rather
/// than to be fast. Nothing here is a model for the Linux daemon, which has
/// SQLite (D-3).
///
/// An actor: the responder, the link and the command loop all reach it, and none
/// of them is on the same isolation domain.
public actor ProbeStore: HistoryStoring {
    /// One item, exactly as the wire describes it plus whatever bytes are held.
    ///
    /// The wire shape is the storage shape here, which is the one place that is
    /// the right answer: this store's whole job is to be a peer, so a mapping
    /// layer between the two would be a second thing that can be wrong.
    struct Entry: Codable, Sendable {
        var meta: SyncClipMeta
        /// Keyed by ``RepresentationKey/canonical``, because a `Codable`
        /// dictionary needs a string key and the canonical media type is the
        /// one both platforms agree on.
        var payloads: [String: Data]
    }

    struct Contents: Codable, Sendable {
        var items: [String: Entry] = [:]
        var tombstones: [String: Tombstone] = [:]
        var peers: [String: StoredPeer] = [:]
    }

    /// A paired peer as this store keeps it: the wire record, plus the two
    /// per-peer facts `PairedDeviceStoring` holds beside it.
    struct StoredPeer: Codable, Sendable {
        var certificateDER: Data
        var deviceName: String
        var platform: String
        var pairedAt: Date
        var highestProtocolSeen: Int?
        var livePushChoice: String?
    }

    private let url: URL
    /// Internal rather than private: Swift scopes `private` to the file, and
    /// the writes are in `ProbeStore+Rules.swift`.
    public var maximumItems: Int?
    public var maximumAge: TimeInterval?

    var contents: Contents

    /// The peer table, for the `PairedDeviceStoring` half in
    /// `ProbeStore+Pairing.swift`.
    var storedPeers: [String: StoredPeer] {
        get { contents.peers }
        set { contents.peers = newValue }
    }

    /// Writes the file, for the same extension.
    func persist() throws { try save() }

    /// Opens or creates the file.
    ///
    /// A store whose file will not parse is refused rather than silently
    /// replaced: the runbook's whole value is that a surprising result is worth
    /// investigating, and quietly starting over destroys the evidence.
    /// - Parameters:
    ///   - url: The probe history file.
    ///   - maximumItems: The unpinned count limit, or nil.
    ///   - maximumAge: The unpinned age limit in seconds, or nil.
    public init(url: URL, maximumItems: Int? = nil, maximumAge: TimeInterval? = nil) throws {
        self.maximumItems = maximumItems
        self.maximumAge = maximumAge
        self.url = url
        guard FileManager.default.fileExists(atPath: url.path) else {
            contents = Contents()
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Self.write(Contents(), to: url)
            return
        }
        contents = try JSONDecoder().decode(Contents.self, from: try Data(contentsOf: url))
    }

    // MARK: - HistoryStoring

    /// Never includes concealed content, and never includes an item the store
    /// holds no bytes for.
    ///
    /// The second half is `SyncClipMeta`'s rule about representation lists: a
    /// list is a claim about what its owner can serve, so an item learned from a
    /// peer and not yet fetched is offered promising nothing.
    public func syncIndex(since cursor: Date?) -> [SyncClipMeta] {
        contents.items.values
            .filter { entry in
                guard !entry.meta.isConcealed else { return false }
                guard let cursor else { return true }
                return entry.meta.createdAt > cursor
            }
            .map(Self.servable)
            .sorted { $0.createdAt < $1.createdAt }
    }

    public func tombstones(since cursor: Date?) -> [Tombstone] {
        contents.tombstones.values
            .filter { tombstone in
                guard let cursor else { return true }
                return tombstone.deletedAt > cursor
            }
            .sorted { $0.deletedAt > $1.deletedAt }
    }

    public func recordTombstone(_ tombstone: Tombstone) throws {
        perform([.recordTombstone(tombstone)])
        try save()
    }

    /// Nil for content this store does not hold, and for concealed content.
    ///
    /// Both, for the reason the protocol gives: a `contentHash` names content
    /// without carrying it, so a peer can ask for one it was never offered, and
    /// a non-nil answer would confirm a guess as well as serve it.
    public func payload(for contentHash: String, key: RepresentationKey) -> Data? {
        guard let entry = contents.items[contentHash], !entry.meta.isConcealed else { return nil }
        return entry.payloads[key.canonical]
    }

    /// Stores visible peer content and fills missing representations, returning whether the offer was accepted.
    @discardableResult
    public func capture(_ meta: SyncClipMeta, payloads: [RepresentationKey: Data]) throws -> Bool {
        guard
            HistoryRules.retains(
                meta,
                clips: contents.items.mapValues { ClipState($0.meta) },
                maximumItems: maximumItems,
                maximumAge: maximumAge,
                now: Date())
        else { return false }
        let entry = contents.items[meta.contentHash]
        let held = entry.map { ClipState($0.meta) }
        let deletion = contents.tombstones[meta.contentHash]
        guard HistoryRules.admits(meta, onto: held, deletion: deletion, now: Date()) else { return false }
        store(
            HistoryRules.received(meta, onto: held, picture: nil),
            for: meta,
            payloads: Self.canonical(payloads).merging(entry?.payloads ?? [:]) { _, held in held }
        )
        perform(retentionPlan([], now: Date()))
        try save()
        return true
    }

    /// Plans and applies the peer's items and tombstones at `receivedAt` without leaving store isolation.
    /// Returns the pre-merge index and the actions for payload fetch planning.
    @discardableResult
    public func mergeRemote(
        items: [SyncClipMeta], tombstones: [Tombstone], receivedAt: Date
    ) throws -> (localItems: [SyncClipMeta], actions: [MergeAction]) {
        let localItems = syncIndex(since: nil)
        let raw = MergeEngine.plan(
            MergeInput(
                localItems: localItems,
                localTombstones: self.tombstones(since: nil),
                remoteItems: items,
                remoteTombstones: tombstones,
                now: receivedAt
            )
        )
        let plan = retentionPlan(raw, now: receivedAt)
        perform(plan)
        try save()
        return (localItems, plan)
    }

    /// Applies a plan under local retention.
    /// - Parameter actions: The proposed writes.
    public func applyRemote(_ actions: [MergeAction]) throws {
        perform(retentionPlan(actions, now: Date()))
        try save()
    }

    // MARK: - Local edits, for the runbook

    /// Records something copied on this peer.
    @discardableResult
    public func add(_ meta: SyncClipMeta, payloads: [RepresentationKey: Data]) throws -> Bool {
        let entry = contents.items[meta.contentHash]
        let clip = HistoryRules.copied(
            ClipState(meta),
            provenKind: nil,
            onto: entry.map { ClipState($0.meta) },
            deletion: contents.tombstones[meta.contentHash],
            now: Date()
        )
        store(
            clip,
            for: meta,
            payloads: (entry?.payloads ?? [:]).merging(Self.canonical(payloads)) { _, copied in copied }
        )
        perform(retentionPlan([], now: Date()))
        try save()
        return entry == nil
    }

    /// Flips a pin and stamps the register that carries it to peers.
    ///
    /// Writing the flag without the register is the mistake the real store
    /// documents: the pin would never win a merge and the change would silently
    /// fail to propagate.
    public func setPin(
        _ isPinned: Bool,
        contentHash: String,
        deviceID: SyncDeviceID,
        at now: Date
    ) throws -> Bool {
        guard let entry = contents.items[contentHash] else { return false }
        var clip = ClipState(entry.meta)
        clip.isPinned = isPinned
        clip.pinnedAt = now
        clip.pinnedBy = deviceID.hex
        rewrite(contentHash, to: clip)
        try save()
        return true
    }

    /// Deletes, and writes the tombstone that stops the next sync bringing it
    /// back.
    public func delete(contentHash: String, deviceID: SyncDeviceID, at now: Date) throws -> Bool {
        guard let entry = contents.items.removeValue(forKey: contentHash) else { return false }
        let tombstone = HistoryRules.tombstone(
            deleting: contentHash,
            createdAt: entry.meta.createdAt,
            isConcealed: entry.meta.isConcealed,
            by: deviceID,
            now: now
        )
        if let tombstone { perform([.recordTombstone(tombstone)]) }
        try save()
        return true
    }

    /// Everything held, concealed items included, for `dump`.
    public func everything() -> [SyncClipMeta] {
        contents.items.values.map(\.meta).sorted { $0.createdAt > $1.createdAt }
    }

    /// The bytes held for one item, keyed canonically.
    public func heldPayloads(for contentHash: String) -> [RepresentationKey: Data] {
        var held: [RepresentationKey: Data] = [:]
        for (canonical, data) in contents.items[contentHash]?.payloads ?? [:] {
            held[RepresentationKey(canonical: canonical)] = data
        }
        return held
    }

    // MARK: - Internals

    private func save() throws {
        try Self.write(contents, to: url)
    }

    /// Written atomically, so a crash mid-write leaves the previous store rather
    /// than half of the new one.
    ///
    /// `Data.write(options: .atomic)` rather than a hand-rolled write-and-replace:
    /// it already writes to a sibling and renames, and it does so on both
    /// platforms. `FileManager.replaceItemAt` does not — on swift-corelibs
    /// Foundation it refuses a destination that is not there, which is every
    /// first write.
    private static func write(_ contents: Contents, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(contents).write(to: url, options: .atomic)
    }
}
