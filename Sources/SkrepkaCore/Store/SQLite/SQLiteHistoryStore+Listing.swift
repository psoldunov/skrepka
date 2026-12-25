// What a client outside this process needs to list the history. Fenced to Linux
// with the rest of the SQLite engine (D-3), and Linux-only for a second reason
// besides: the only caller is the Phase 6 daemon's D-Bus interface, and macOS
// has no equivalent client — its picker reads the store in-process and takes
// `ClipSummary` directly.
#if os(Linux)

    import Foundation
    import SkrepkaSync

    extension SQLiteHistoryStore {
        /// One row, as something outside the process can name and act on it.
        ///
        /// ``ClipSummary`` alone is not enough for an IPC client, and the two
        /// missing pieces are both about acting rather than drawing:
        ///
        /// - **``contentHash``**, because it is the identity of a clip
        ///   everywhere else in Skrepka. A client that has listed the history
        ///   and wants to copy one entry needs a name for it that survives
        ///   another clip arriving in between, which a position does not.
        /// - **``representationTypes``**, because a client has to decide whether
        ///   it can do anything useful with an entry before asking for it — a
        ///   GNOME menu that offers to paste an image it cannot render is worse
        ///   than one that does not offer.
        ///
        /// Neither is added to `ClipSummary` itself. That type is read by the
        /// macOS picker twenty rows at a time and neither field would be used
        /// there, which is the test D-9 sets for a seam introduced for Linux:
        /// would this change be worth making if Linux did not exist?
        public struct ClipListing: Sendable, Hashable {
            public let summary: ClipSummary
            public let contentHash: String
            /// The stored representation identifiers, sorted. Pasteboard type
            /// identifiers as the store holds them, not canonical media types —
            /// mapping between the two belongs to `RepresentationKeyMap` and its
            /// caller, not to a storage read.
            public let representationTypes: [String]
            /// The representation identifiers whose bytes this device holds.
            ///
            /// An entry learned from a peer has an index before it has payload
            /// bytes, so this stays separate from `representationTypes`: callers
            /// can draw a capability without claiming a preview they cannot send.
            public let localRepresentationTypes: [String]
            /// The device that recorded the row, as hex — nil for a row
            /// recorded here before this device had a sync identity.
            public var originDeviceID: String? { clip.originDeviceID }
            /// The size the row's index gives its file bundle, held or not —
            /// what tells a bundle still to come from one over this device's
            /// file-size limit. Nil for a row with no bundle.
            public let fileBundleBytes: Int?
            let clip: ClipState

            /// See ``SkrepkaSync/ClipState/isForeign(to:)``.
            ///
            /// - Parameter localDeviceID: this device's identity as hex, nil when unknown.
            public func isForeign(to localDeviceID: String?) -> Bool { clip.isForeign(to: localDeviceID) }
        }

        /// The whole history, newest first with pinned entries hoisted.
        ///
        /// Same order and same projection as ``summaries()``, because a daemon
        /// and a picker showing different orders for one history is exactly the
        /// drift `ClipProjection` exists to prevent. This is that method plus
        /// two joins, not a second ordering.
        ///
        /// **Concealed entries are included.** That is deliberate and it is not
        /// a leak of the kind D-7 governs: D-7 keeps concealed content off the
        /// *wire*, and this is the local user's own history read by the local
        /// user's own session bus. `summaries()` includes them too, and the
        /// macOS picker draws them. What no caller gets is the bytes without
        /// asking, and what no *peer* gets is either.
        ///
        /// - Parameter hashPrefix: only the entries whose content hash starts
        ///   with this, without reading the others.
        public func listing(hashPrefix: String? = nil) throws -> [ClipListing] {
            let filter = hashPrefix.map(ClipFilter.contentHashPrefix) ?? .everything
            let rows = try clipRows(filter, trailing: "ORDER BY created_at DESC, rowid ASC")
            let indexes = try representationIndexes(filter)
            let localTypes = try locallyHeldRepresentationTypes(filter)
            let rowsByID = Dictionary(rows.map { ($0.id, $0) }) { first, _ in first }
            let ordered = ClipProjection(ordered: rows.map(\.summary)).items
            return ordered.compactMap { summary in
                rowsByID[summary.id].map { row in
                    ClipListing(
                        summary: summary,
                        contentHash: row.contentHash,
                        representationTypes: (indexes[row.id]?.keys).map { $0.sorted() } ?? [],
                        localRepresentationTypes: localTypes[row.id] ?? [],
                        fileBundleBytes: indexes[row.id]?[FileBundle.storageType],
                        clip: row.clip
                    )
                }
            }
        }

        /// The locally held types of the entries `filter` admits, without reading a payload blob.
        ///
        /// `bytes IS NOT NULL` is answered from SQLite's record metadata, so a
        /// history listing can identify previewable rows without loading pictures.
        private func locallyHeldRepresentationTypes(_ filter: ClipFilter) throws -> [UUID: [String]] {
            var sql = "SELECT clip_id, \"type\" FROM clip_representation WHERE bytes IS NOT NULL"
            if let condition = filter.condition {
                sql += " AND clip_id IN (SELECT id FROM clip WHERE \(condition))"
            }
            var result: [UUID: [String]] = [:]
            try database.query(sql, filter.values) { statement in
                guard let idText = statement.text(0), let id = UUID(uuidString: idText),
                    let type = statement.text(1)
                else { return }
                result[id, default: []].append(type)
            }
            return result.mapValues { $0.sorted() }
        }
    }

#endif
