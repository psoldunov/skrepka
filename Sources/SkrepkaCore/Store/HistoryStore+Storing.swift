// The SwiftData store's conformance to `SkrepkaSync.HistoryStoring`, in a file of
// its own so nothing already written for macOS had to move for it. Linux gets a
// separate SQLite conformance in `Store/SQLite/` (D-3, D-9).
#if canImport(SwiftData)

    import Foundation
    import SkrepkaSync
    import SwiftData
    import os

    /// `HistoryStore` as a sync peer sees it.
    ///
    /// Four of the six requirements are already public API of the store and are
    /// witnessed as they stand — an actor-isolated synchronous method satisfies an
    /// `async` requirement, so the `@MainActor` hop happens at the call site. The
    /// two written here are the ones only a transport asks for: one representation
    /// out, and one item in from a peer.
    ///
    /// `nonisolated` on the conformance rather than the inferred main-actor one:
    /// `HistoryStoring` refines `Sendable`, and an isolated conformance cannot
    /// satisfy that. The witnesses stay main-actor either way.
    extension HistoryStore: nonisolated HistoryStoring {
        /// The bytes of one representation, or nil when this store will not hand
        /// them over.
        ///
        /// Nil covers four ordinary answers and no faults: the content was
        /// evicted, the row came from a peer and its payload has not been fetched,
        /// this machine holds the item in some other representation, or the entry
        /// is concealed.
        ///
        /// **Concealed content is filtered here as well as in
        /// ``syncIndex(since:)``.** Omitting it from the index is not enough: a
        /// peer names content by `contentHash`, which is unsalted SHA-256 over the
        /// kind and the text (``ClipItem/hash(kind:text:payload:)``), so a peer
        /// that guesses a secret can ask for its hash without ever having been
        /// offered it. A non-nil answer would confirm the guess and return the
        /// secret in the clear, which is exactly what D-7 says must not cross the
        /// wire.
        public func payload(for contentHash: String, key: RepresentationKey) throws -> Data? {
            guard let record = try recordMatching(contentHash: contentHash) else { return nil }
            guard !record.isConcealed else { return nil }
            let payload = try ClipRecordMapping.decodePayload(record.payloadData)
            for type in Self.localTypes(for: key) {
                if let data = payload.data(forType: type) { return data }
            }
            return nil
        }

        /// Records an item learned from a peer, with whatever payload bytes came
        /// with it.
        ///
        /// Applies local retention without writing tombstones.
        ///
        /// **Draws the row's picture out of the arriving bytes**, because nothing
        /// else will: no thumbnail crosses the wire, and the local detail pass
        /// never sees content a peer sent. Drawn from what *arrives* rather than
        /// from the merged row, so a fetch that splits across rounds draws on
        /// whichever round carries the picture. A path a peer supplies is never
        /// opened.
        ///
        /// Asynchronous for the reason ``capture(_:)`` is: decoding a picture and
        /// re-encoding it belongs off this actor, and a sync round spends up to
        /// `PeerLink.payloadBudgetPerSync` on payloads.
        ///
        /// **The lookup, the insert and the save are contiguous and sit after the
        /// last suspension**, and that is the whole of what stops two peer links
        /// learning the same content from both inserting a row for it. Anything
        /// added between them has to be synchronous.
        ///
        /// - Returns: true if the offer was accepted, including when its bytes
        ///   were already held.
        /// - Parameters:
        ///   - meta: The offered row.
        ///   - payloads: The representations delivered with it.
        @discardableResult
        public func capture(_ meta: SyncClipMeta, payloads: [RepresentationKey: Data]) async throws -> Bool {
            SkrepkaLog.noteConcealedOffers(in: [.insert(meta)])
            let preview = try await preview(for: meta, from: payloads)

            guard try retentionAllows(meta, now: Date()) else { return false }
            let existing = try recordMatching(contentHash: meta.contentHash)
            let held = existing.map(ClipRecordMapping.clip(from:))
            let deletion = try tombstone(for: meta.contentHash)
            guard HistoryRules.admits(meta, onto: held, deletion: deletion, now: Date()) else { return false }
            let arrived = try missing(from: payloads, in: existing, held: held)
            var picture = ImageFileProbe.arrivedPicture(in: arrived)
            if picture != nil, picture?.width == nil, let drawn = preview?.pixelSize {
                picture = (drawn.width, drawn.height)
            }
            let clip = HistoryRules.received(meta, onto: held, picture: picture)
            guard clip != held || !arrived.isEmpty else { return true }

            do {
                let record = try existing ?? ClipRecordMapping.makeRecord(from: meta, clip: clip)
                try fill(record, with: arrived)
                if let held { ClipRecordMapping.write(clip, over: held, to: record) }
                let isOnePicture =
                    !clip.holdsSeveralFiles && ClipKind(rawValue: clip.kind)?.canPreview == true
                if isOnePicture, record.thumbnailData == nil, !arrived.isEmpty {
                    record.thumbnailData = preview?.thumbnail
                }
                if existing == nil { context.insert(record) }
                try context.save()
                project(upserts: [ClipRecordMapping.summary(from: record, clip: clip)])
            } catch {
                context.rollback()
                throw error
            }
            sweepRetention()
            return true
        }

        /// The bytes of an offer the row lacks. Reads what the row holds only when
        /// some came: most offers are metadata the transport has not fetched
        /// against yet.
        private func missing(
            from payloads: [RepresentationKey: Data], in record: ClipRecord?, held: ClipState?
        ) throws -> [String: Data] {
            guard !payloads.isEmpty else { return [:] }
            return ForeignFileGuard.missing(
                from: payloads,
                in: held,
                holding: try record.map(ClipRecordMapping.heldTypes(of:)) ?? [],
                localDeviceID: localDeviceID
            )
        }

        /// The picture this offer should draw, or nil when it should draw none.
        ///
        /// Gated on ``ClipKind/canPreview`` as ``ThumbnailRenderer/details(for:)``
        /// is, or two machines draw one clip differently: a rich-text clipping may
        /// well carry a PNG, and draws no picture where it was copied. The kind on
        /// the *offer* will do, because ``ClipKind/hashDomain`` is part of
        /// `contentHash`; within the file-system kinds the row's own is checked
        /// before anything is written.
        ///
        /// The row is read here only to spare a render nobody will see, and
        /// **nothing read here may be carried across the await and written**: the
        /// row can change while the picture is drawn.
        private func preview(
            for meta: SyncClipMeta,
            from payloads: [RepresentationKey: Data]
        ) async throws -> ThumbnailMaker.Preview? {
            guard !meta.isConcealed, !payloads.isEmpty, (meta.fileCount ?? 0) <= 1,
                ClipKind(rawValue: meta.kind)?.canPreview == true
            else { return nil }
            let record = try recordMatching(contentHash: meta.contentHash)
            guard record?.thumbnailData == nil, record?.isConcealed != true else { return nil }
            let arriving = try missing(
                from: payloads, in: record, held: record.map(ClipRecordMapping.clip(from:)))
            guard !arriving.isEmpty else { return nil }
            return await thumbnailRenderer.preview(ofArriving: arriving)
        }

        /// Adds bytes a row lacks. The offered index is merged rather than
        /// replaced: a fetch that brought one of two representations must not
        /// retract the peer's claim about the other.
        private func fill(_ record: ClipRecord, with arrived: [String: Data]) throws {
            guard !arrived.isEmpty else { return }
            let held = try ClipRecordMapping.decodePayload(record.payloadData).representations
            let payload = ClipPayload(representations: held.merging(arrived) { local, _ in local })
            let heldIndex = RepresentationIndex.make(from: payload)
            let offered = try RepresentationIndex.decode(record.representationIndex ?? Data())
            record.payloadData = try ClipRecordMapping.encode(payload)
            record.heldRepresentationIndex = try RepresentationIndex.encode(heldIndex)
            record.representationIndex = try RepresentationIndex.encode(
                offered.merging(heldIndex) { _, actual in actual })
        }

        /// Pasteboard types that can serve `key`, best first.
        ///
        /// `origin` first because it is the sender's own name for the
        /// representation and is exact when the sender was a Mac. It is a MIME
        /// target when the sender was not, which no macOS payload is keyed by, so
        /// the canonical mapping is the fallback that answers either way.
        private static func localTypes(for key: RepresentationKey) -> [String] {
            [key.origin, RepresentationKeyMap.uti(forCanonical: key.canonical)].compactMap { $0 }
        }
    }

#endif
