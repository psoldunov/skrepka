// Maps the SwiftData ClipRecord, so it belongs to that conformance. The Linux
// SQLite store has its own mapping (D-9).
#if canImport(SwiftData)

    import Foundation
    import SkrepkaSync

    /// Conversions between the persisted ``ClipRecord`` and the value types the
    /// rest of the app uses. Kept out of `ClipRecord` so the model stays a shape.
    enum ClipRecordMapping {
        private static let encoder: PropertyListEncoder = {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            return encoder
        }()

        static func encode(_ payload: ClipPayload) throws -> Data {
            try encoder.encode(payload.representations)
        }

        static func decodePayload(_ data: Data) throws -> ClipPayload {
            guard !data.isEmpty else { return ClipPayload(representations: [:]) }
            let representations = try PropertyListDecoder().decode([String: Data].self, from: data)
            return ClipPayload(representations: representations)
        }

        /// A row for a copy made on this device.
        ///
        /// - Parameter details: what the off-actor detail pass read off the
        ///   copied content — see ``ThumbnailRenderer``.
        static func makeRecord(
            from item: ClipItem,
            clip: ClipState,
            details: ClipDetails
        ) throws -> ClipRecord {
            let record = ClipRecord(id: item.id, contentHash: item.contentHash, clip: clip)
            record.byteCount = details.byteCount
            record.thumbnailData = details.preview?.thumbnail
            record.stackIcons = details.stackIcons
            record.payloadData = try encode(item.payload)
            record.representationIndex = try RepresentationIndex.encode(
                RepresentationIndex.make(from: item.payload))
            record.heldRepresentationIndex = record.representationIndex
            return record
        }

        /// A row for content learned from a peer, with the sizes it claims and no
        /// bytes: metadata is eager and payload is lazy (design §7), and the
        /// index is what tells the fetch what there is to ask for.
        static func makeRecord(from meta: SyncClipMeta, clip: ClipState) throws -> ClipRecord {
            let record = ClipRecord(contentHash: meta.contentHash, clip: clip)
            record.representationIndex = try RepresentationIndex.encode(
                RepresentationKeyMap.byteCounts(from: meta.representations))
            record.heldRepresentationIndex = Data()
            return record
        }

        /// What the row says, as the history rules read it.
        static func clip(from record: ClipRecord) -> ClipState {
            ClipState(
                kind: record.kindRaw,
                text: record.text,
                sourceBundleID: record.sourceBundleID,
                createdAt: record.createdAt,
                isPinned: record.isPinned,
                pinnedAt: record.pinnedAt,
                pinnedBy: record.pinnedBy,
                isConcealed: record.isConcealed,
                imageWidth: record.imageWidth,
                imageHeight: record.imageHeight,
                originDeviceID: record.originDeviceID,
                fileURLStrings: record.fileURLStrings,
                fileCount: record.fileCount
            )
        }

        /// Writes what the rules changed from `held`, leaving the other columns
        /// clean. The origin and a peer's file count never change after the insert.
        static func write(_ clip: ClipState, over held: ClipState, to record: ClipRecord) {
            func set<Value: Equatable>(
                _ column: ReferenceWritableKeyPath<ClipRecord, Value>,
                _ field: KeyPath<ClipState, Value>
            ) {
                guard clip[keyPath: field] != held[keyPath: field] else { return }
                record[keyPath: column] = clip[keyPath: field]
            }
            set(\.kindRaw, \.kind)
            set(\.text, \.text)
            set(\.sourceBundleID, \.sourceBundleID)
            set(\.createdAt, \.createdAt)
            set(\.isPinned, \.isPinned)
            set(\.pinnedAt, \.pinnedAt)
            set(\.pinnedBy, \.pinnedBy)
            set(\.isConcealed, \.isConcealed)
            set(\.imageWidth, \.imageWidth)
            set(\.imageHeight, \.imageHeight)
            set(\.fileURLStrings, \.fileURLStrings)
        }

        /// The types the row has bytes for. Only a row written before the index
        /// existed has its payload decoded to say.
        static func heldTypes(of record: ClipRecord) throws -> Set<String> {
            guard let index = record.heldRepresentationIndex else {
                return Set(try decodePayload(record.payloadData).representations.keys)
            }
            return Set(try RepresentationIndex.decode(index).keys)
        }

        /// Projects the persisted row into a picker summary without reading its payload or previews.
        static func summary(from record: ClipRecord) -> ClipSummary {
            summary(from: record, clip: clip(from: record))
        }

        /// ``summary(from:)`` for a caller that has just read or written `clip`.
        /// Reading a record twice is a tenth of what a merge costs.
        static func summary(from record: ClipRecord, clip: ClipState) -> ClipSummary {
            ClipSummary(
                id: record.id,
                clip: clip,
                byteCount: record.byteCount,
                hasThumbnail: record.thumbnailData != nil,
                hasStackIcons: !(record.stackIcons ?? []).isEmpty
            )
        }

        /// The files an entry holds, for the paste that restores them.
        static func fileURLs(from record: ClipRecord) -> [URL] {
            (record.fileURLStrings ?? []).compactMap(URL.init(string:))
        }
    }

#endif
