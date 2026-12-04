import Foundation
import SkrepkaSync
import Testing

@testable import SkrepkaCore

/// The lazy half of design §7: a row learned from a peer arrives with metadata
/// and no bytes, and the transport fills it in afterwards.
///
/// Split from `HistoryStoringSyncTests.swift` because filling a row is its own
/// question with its own failure modes — arriving in instalments, arriving for
/// content this machine captured itself — and because the two engines have
/// disagreed about it. Still an extension on the same suite, so a divergence
/// fails the one suite a reader is already watching.
extension HistoryStoringTests {
    // MARK: - Filling in a learned row
    /// The transition the two cases above cover only the ends of: metadata is
    /// eager and payload is lazy (design §7), so the row lands empty and the
    /// transport fetches the bytes afterwards. A second capture is the only way
    /// they can arrive.
    ///
    /// It is also where the offer changes, and both engines have to change it at
    /// the same instant. `SyncClipMeta.representations` claims what its owner can
    /// serve: Mac A holds an item as text and PDF, Linux B learns it and fetches
    /// only the text, and B advertising the PDF to Mac C promises bytes C will ask
    /// B for and B cannot send. The row keeps the peer's claim internally — one
    /// with nothing to request syncs as a ghost — so this is the offering side.
    @Test("Bytes fetched later fill in a row learned from a peer", arguments: HistoryStoreEngine.all)
    func captureFillsInAPayloadFetchedLater(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        let meta = EngineFixtures.meta("from a peer")
        let bytes = Data("from a peer".utf8)
        try await store.capture(meta, payloads: [:])
        #expect(try await store.syncIndex(since: nil).first?.representations.isEmpty == true)

        try await store.capture(meta, payloads: [EngineFixtures.plainTextKey: bytes])

        // One row, now with something to paste — and now worth offering bytes for.
        #expect(try await store.summaries().map(\.text) == ["from a peer"])
        #expect(try await store.payload(for: meta.contentHash, key: EngineFixtures.plainTextKey) == bytes)
        #expect(try await store.syncIndex(since: nil).first?.representations == meta.representations)
    }

    /// **A fetch that arrives in instalments must land all of them**, and both
    /// engines have to agree that it does.
    ///
    /// `SyncExchange` fetches one item's missing representations together, but it
    /// can come back with only some: its per-round budget runs out mid-item, or
    /// the peer answers an empty final chunk for a representation it no longer
    /// holds. The rest arrives on a later round.
    ///
    /// The SwiftData engine used to guard the whole row — `payloadData.isEmpty` —
    /// so once anything had landed, everything after it was dropped while the
    /// stored index went on reporting it missing. That is a fetch repeated every
    /// `PeerLink.resyncInterval` forever, for bytes that never land. The SQLite
    /// engine guarded per representation and did not have it, which is the worse
    /// half: two engines disagreeing about the same question.
    @Test(
        "Representations that arrive in separate fetches all land",
        arguments: HistoryStoreEngine.all
    )
    func captureFillsRepresentationsAcrossFetches(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        let meta = EngineFixtures.twoRepresentationMeta("in pieces")
        let plain = Data("plain".utf8)
        let rich = Data("rich".utf8)

        // Learned from a peer with no bytes at all, then filled one at a time.
        try await store.capture(meta, payloads: [:])
        try await store.capture(meta, payloads: [EngineFixtures.plainTextKey: plain])
        try await store.capture(meta, payloads: [EngineFixtures.richTextKey: rich])

        #expect(try await store.summaries().count == 1)
        #expect(try await store.payload(for: meta.contentHash, key: EngineFixtures.plainTextKey) == plain)
        #expect(try await store.payload(for: meta.contentHash, key: EngineFixtures.richTextKey) == rich)
    }

    /// Live push names the same stored version that an index offer would name.
    @Test("A live push uses the persisted copy time", arguments: HistoryStoreEngine.all)
    func livePushUsesThePersistedCopyTime(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        let now = Date()
        let copied = EngineFixtures.item("re-copy", at: now)
        let tombstone = Tombstone(
            contentHash: copied.contentHash,
            deletedAt: now.addingTimeInterval(120),
            deviceID: EngineFixtures.peerDevice
        )
        try await store.recordTombstone(tombstone)
        try #require(await store.capture(copied))

        let sentAt = try #require(await store.livePushCreatedAt(for: copied))
        let indexedAt = try #require(try await store.syncIndex(since: nil).first?.createdAt)
        #expect(WireTimestamp(sentAt) == WireTimestamp(indexedAt))
        #expect(WireTimestamp(sentAt).milliseconds == WireTimestamp(tombstone.deletedAt).milliseconds + 1)
    }

    /// A newer push advances the persisted version even when its bytes are already held.
    @Test(
        "Peer pushes advance the copy time only when newer",
        arguments: HistoryStoreEngine.all)
    func acceptedPushAdvancesTheStoredVersion(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        let old = EngineFixtures.meta("repeated push", at: EngineFixtures.at(1))
        let newest = EngineFixtures.meta("repeated push", at: EngineFixtures.at(3))
        let delayed = EngineFixtures.meta("repeated push", at: EngineFixtures.at(2))
        let bytes = [EngineFixtures.plainTextKey: Data("repeated push".utf8)]

        try #require(try await store.capture(old, payloads: bytes))
        try #require(try await store.capture(newest, payloads: bytes))
        #expect(try await store.syncIndex(since: nil).first?.createdAt == newest.createdAt)
        #expect(try await store.capture(delayed, payloads: bytes))
        #expect(try await store.syncIndex(since: nil).first?.createdAt == newest.createdAt)
    }

    /// An older offer supplies the bytes still missing after a local re-copy.
    @Test("Delayed peer bytes fill a row re-copied locally", arguments: HistoryStoreEngine.all)
    func delayedPeerBytesFillALocalRecopy(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        let older = EngineFixtures.meta("repeated", at: EngineFixtures.at(1))
        let recopy = EngineFixtures.item("repeated", at: EngineFixtures.at(2))
        try await store.applyRemote([.insert(older)])
        try #require(await store.capture(recopy))
        try #require(try await store.payload(for: older.contentHash, key: EngineFixtures.plainTextKey) == nil)

        let bytes = Data("repeated".utf8)
        #expect(try await store.capture(older, payloads: [EngineFixtures.plainTextKey: bytes]))
        #expect(try await store.payload(for: older.contentHash, key: EngineFixtures.plainTextKey) == bytes)
        #expect(try await store.syncIndex(since: nil).first?.createdAt == recopy.createdAt)
    }

    /// A peer cannot fill the missing bytes of a row marked concealed by a local re-copy.
    @Test("An older offer cannot fill a concealed row", arguments: HistoryStoreEngine.all)
    func delayedPeerBytesCannotFillAConcealedRow(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        let offered = EngineFixtures.meta("concealed", at: EngineFixtures.at(1))
        let recopy = EngineFixtures.item("concealed", concealed: true, at: EngineFixtures.at(2))
        try await store.applyRemote([.insert(offered)])
        try #require(await store.capture(recopy))

        let bytes = Data("concealed".utf8)
        #expect(try await !store.capture(offered, payloads: [EngineFixtures.plainTextKey: bytes]))
        #expect(try await store.syncIndex(since: nil).isEmpty)
    }

    /// Applies a plan derived before another capture replaced the row's version.
    @Test("A delayed delete preserves a newer copy", arguments: HistoryStoreEngine.all)
    func delayedDeletePreservesNewerCopy(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        let now = Date()
        let newer = EngineFixtures.meta("recopied", at: now)
        try await store.applyRemote([.insert(newer)])
        let tombstone = Tombstone(
            contentHash: newer.contentHash,
            deletedAt: now.addingTimeInterval(-1),
            deviceID: EngineFixtures.peerDevice
        )

        try await store.applyRemote([
            .recordTombstone(tombstone), .deleteLocally(contentHash: newer.contentHash),
        ])
        #expect(try await store.syncIndex(since: nil).first?.createdAt == newer.createdAt)
    }

    /// Applies a pin action derived before the more recent register landed.
    @Test("A delayed pin action preserves the newer register", arguments: HistoryStoreEngine.all)
    func delayedPinPreservesNewerRegister(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        let now = Date()
        let meta = EngineFixtures.meta("pin race", at: now.addingTimeInterval(-2))
        let newer = LWWRegister(value: false, timestamp: now, deviceID: EngineFixtures.localDevice)
        let older = LWWRegister(
            value: true, timestamp: now.addingTimeInterval(-1), deviceID: EngineFixtures.peerDevice)
        try await store.applyRemote([
            .insert(meta), .applyPin(contentHash: meta.contentHash, register: newer),
        ])

        try await store.applyRemote([.applyPin(contentHash: meta.contentHash, register: older)])
        #expect(try await store.syncIndex(since: nil).first?.isPinned == newer)
    }

    /// Identity is `contentHash`, so a peer can name content this machine
    /// captured itself. Filling in absent bytes must not become a way to replace
    /// bytes that are there.
    @Test(
        "A later capture never overwrites payload bytes this store holds",
        arguments: HistoryStoreEngine.all
    )
    func captureNeverOverwritesHeldBytes(engine: HistoryStoreEngine) async throws {
        let store = try await Self.makeStore(engine)
        #expect(await store.capture(EngineFixtures.item("mine", at: EngineFixtures.at(1))))
        let meta = EngineFixtures.meta("mine")
        try await store.capture(meta, payloads: [EngineFixtures.plainTextKey: Data("theirs".utf8)])

        #expect(try await store.summaries().count == 1)
        #expect(
            try await store.payload(for: meta.contentHash, key: EngineFixtures.plainTextKey)
                == Data("mine".utf8)
        )
    }
}
