import Foundation

// The two requests that read history out of this device: an index, and the
// bytes of something in it. Here rather than in `SyncResponder.swift` for
// length alone — they share its per-connection state, which is why that
// state is internal rather than private.
extension SyncResponder {
    /// What this peer may be offered now: its capabilities, and this device's
    /// file-size limit as it stands at this moment rather than at `hello`.
    func currentFilter() async -> CapabilityFilter {
        peerFilter.limitingFiles(to: await fileSync.maximumBytes)
    }

    /// Pages the history and deletions newer than the cursor in their store order.
    ///
    /// - Parameter cursor: The creation date to start after, or nil for all.
    /// - Returns: The index frames to send.
    /// - Throws: When the store cannot be read or a page cannot be encoded.
    func answerIndexRequest(since cursor: Date?) async throws -> [SyncMessage] {
        let filter = await currentFilter()
        let items = try await store.syncIndex(since: cursor).map(filter.meta)
        let tombstones = try await store.tombstones(since: cursor)
        let pages = try indexPages(items: items, tombstones: tombstones)
        recordOffer(items)
        return pages
    }

    /// Packs entries from both lists into frames within the wire decoder's limits.
    private func indexPages(items: [SyncClipMeta], tombstones: [Tombstone]) throws -> [SyncMessage] {
        var items = items[...]
        var tombstones = tombstones[...]
        var pages: [SyncMessage] = []
        repeat {
            var budget = IndexPageBudget()
            let itemPage = try budget.take(from: &items, encoding: SyncModelCoding.value)
            let tombstonePage = try budget.take(from: &tombstones, encoding: SyncModelCoding.value)
            guard !itemPage.isEmpty || !tombstonePage.isEmpty || (items.isEmpty && tombstones.isEmpty) else {
                throw SyncProtocolError.indexEntryTooLarge
            }
            pages.append(
                .indexOffer(
                    items: itemPage, tombstones: tombstonePage, isFinal: items.isEmpty && tombstones.isEmpty)
            )
            guard pages.count < SyncLimits.maximumIndexPages || (items.isEmpty && tombstones.isEmpty) else {
                throw SyncProtocolError.indexOfferTooLarge
            }
        } while !items.isEmpty || !tombstones.isEmpty
        return pages
    }

    private struct IndexPageBudget {
        /// Allow for the offer map, its keys, the array headers and the final flag.
        private var bytes = SyncLimits.maximumFrameBodyBytes - 128
        private var values = SyncLimits.maximumWireItemCount - 8

        /// Removes and returns the ordered prefix that fits, charging the budget for its wire cost.
        mutating func take<Entry>(
            from remaining: inout ArraySlice<Entry>,
            encoding: (Entry) -> CBORValue
        ) throws -> [Entry] {
            var end = remaining.startIndex
            for entry in remaining {
                let value = encoding(entry)
                let valueCount = value.wireItemCount
                let byteCount = try CBOREncoder.encode(value).count
                guard byteCount <= bytes, valueCount <= values else { break }
                bytes -= byteCount
                values -= valueCount
                end += 1
            }
            let page = Array(remaining[..<end])
            remaining = remaining[end...]
            return page
        }
    }

    /// Remembers what this connection may go on to ask for the bytes of.
    func recordOffer(_ items: [SyncClipMeta]) {
        let hashes = items.map(\.contentHash)
        if offeredHashes.count + hashes.count > Self.offeredHashLimit {
            offeredHashes = Set(hashes)
        } else {
            offeredHashes.formUnion(hashes)
        }
    }

    /// One slice, so the asking side controls the pace and can resume.
    ///
    /// A hash this connection was never offered is refused rather than answered,
    /// and the two outcomes are deliberately different. A representation this
    /// store cannot serve answers with an empty final chunk at offset zero — the
    /// peer asked whether these bytes are available here, and "no" is an
    /// ordinary answer rather than a fault, which the asking side detects by
    /// comparing what it got against the descriptor's byte count. Giving that
    /// same answer for an *unoffered* hash would let a peer walk arbitrary
    /// hashes and read this device's contents out of which ones come back
    /// non-empty, so the connection goes instead.
    func answerPayloadRequest(
        contentHash: String,
        key: RepresentationKey,
        offset: Int64
    ) async throws -> SyncMessage {
        guard offeredHashes.contains(contentHash) else {
            await connection.close()
            throw SyncTransportError.payloadNotOffered(contentHash: contentHash)
        }
        // A withheld bundle answers as bytes this store cannot serve: the hash
        // was offered, so the request is legitimate, but that form of it was
        // not — the peer has no capability for it, or it is over this device's
        // file-size limit.
        guard
            let payload = try await store.payload(for: contentHash, key: key),
            await currentFilter().offers(key, byteCount: payload.count),
            offset >= 0, offset < Int64(payload.count)
        else {
            return .payloadChunk(
                PayloadChunk(
                    contentHash: contentHash,
                    key: key,
                    offset: offset,
                    bytes: Data(),
                    isFinal: true
                )
            )
        }

        let start = payload.startIndex + Int(offset)
        let end = min(start + SyncLimits.payloadChunkBytes, payload.endIndex)
        return .payloadChunk(
            PayloadChunk(
                contentHash: contentHash,
                key: key,
                offset: offset,
                bytes: Data(payload[start..<end]),
                isFinal: end == payload.endIndex
            )
        )
    }
}
