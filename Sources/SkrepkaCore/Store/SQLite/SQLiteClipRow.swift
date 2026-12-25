// Raw SQLite is the Linux persistence engine (D-3); macOS never resolves the
// CSQLite target, so every file in this directory is fenced to Linux.
#if os(Linux)

    import Foundation
    import SkrepkaSync

    /// One row of the `clip` table.
    ///
    /// The Linux counterpart of `ClipRecord`. A `struct` because nothing here has
    /// identity to share: the row is a snapshot, and the database is the object.
    struct SQLiteClipRow: Sendable, Equatable {
        let id: UUID
        let contentHash: String
        let clip: ClipState
        /// `ClipRecord.byteCount`, `thumbnailData` and `stackIcons`. Always nil:
        /// each needs the detail pass, which is AppKit. The columns exist so a
        /// Linux one would need no migration.
        let contentByteCount: Int?
        let thumbnail: Data?
        let stackIcons: [Data]?

        /// A row about to be written. For content a peer offers, `id` is made
        /// here: identity across machines is `contentHash`.
        init(id: UUID = UUID(), contentHash: String, clip: ClipState) {
            self.id = id
            self.contentHash = contentHash
            self.clip = clip
            contentByteCount = nil
            thumbnail = nil
            stackIcons = nil
        }

        /// The row as the picker lists it.
        var summary: ClipSummary {
            ClipSummary(
                id: id,
                clip: clip,
                byteCount: contentByteCount,
                hasThumbnail: thumbnail != nil,
                hasStackIcons: !(stackIcons ?? []).isEmpty
            )
        }

        /// The files the entry holds, for the paste that restores them. A string
        /// that will not parse as a URL is dropped rather than faulting the list.
        var fileURLs: [URL] { (clip.fileURLStrings ?? []).compactMap(URL.init(string:)) }

        /// The column list every `SELECT` in this store uses, so the order the
        /// reader below assumes cannot drift away from the order the queries ask
        /// for.
        static let columns = """
            id, kind_raw, "text", source_bundle_id, created_at, is_pinned, is_concealed, \
            content_hash, image_width, image_height, content_byte_count, thumbnail, \
            stack_icons, file_urls, pinned_at, pinned_by, origin_device_id, file_count
            """

        static let insert = """
            INSERT INTO clip (\(columns)) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """

        /// Rewrites what a ``ClipState`` says of one row. By id: another row may
        /// hold the same content, concealed or pinned where this one is not.
        /// The origin and a peer's file count never change after the insert.
        static let update = """
            UPDATE clip SET kind_raw = ?, "text" = ?, source_bundle_id = ?, created_at = ?, is_pinned = ?,
                is_concealed = ?, image_width = ?, image_height = ?, file_urls = ?, pinned_at = ?, pinned_by = ?
            WHERE id = ?
            """

        /// Parameters for ``update``, in its order.
        static func updateBindings(id: UUID, clip: ClipState) throws -> [SQLiteValue] {
            [
                .value(clip.kind),
                .value(clip.text),
                .value(clip.sourceBundleID),
                .value(clip.createdAt),
                .value(clip.isPinned),
                .value(clip.isConcealed),
                .value(clip.imageWidth),
                .value(clip.imageHeight),
                .value(try SelectionCoding.encode(fileURLStrings: clip.fileURLStrings)),
                .value(clip.pinnedAt),
                .value(clip.pinnedBy),
                .value(id),
            ]
        }

        /// Parameters for ``insert``, in its column order.
        var bindings: [SQLiteValue] {
            get throws {
                [
                    .value(id),
                    .value(clip.kind),
                    .value(clip.text),
                    .value(clip.sourceBundleID),
                    .value(clip.createdAt),
                    .value(clip.isPinned),
                    .value(clip.isConcealed),
                    .value(contentHash),
                    .value(clip.imageWidth),
                    .value(clip.imageHeight),
                    .value(contentByteCount),
                    .value(thumbnail),
                    .value(try SelectionCoding.encode(stackIcons: stackIcons)),
                    .value(try SelectionCoding.encode(fileURLStrings: clip.fileURLStrings)),
                    .value(clip.pinnedAt),
                    .value(clip.pinnedBy),
                    .value(clip.originDeviceID),
                    .value(clip.fileCount),
                ]
            }
        }

        /// Reads the row the statement is currently on.
        ///
        /// `nil` when a column the schema declares `NOT NULL` will not read as its
        /// Swift type — a row whose `id` is not a `UUID` cannot be named, pinned or
        /// deleted, so returning it would be worse than skipping it. Callers log
        /// and move on, the same way `TombstoneRecordMapping` treats a device
        /// identifier it cannot parse.
        ///
        /// Undecodable file lists or icons are treated as absent so the rest
        /// of the row can still be read.
        init?(statement: SQLiteStatement) {
            guard let idText = statement.text(0),
                let id = UUID(uuidString: idText),
                let kind = statement.text(1),
                let text = statement.text(2),
                let createdAt = statement.date(4),
                let contentHash = statement.text(7)
            else { return nil }

            self.id = id
            self.contentHash = contentHash
            contentByteCount = statement.integer(10)
            thumbnail = statement.blob(11)
            stackIcons = try? SelectionCoding.decodeStackIcons(statement.blob(12))
            clip = ClipState(
                kind: kind,
                text: text,
                sourceBundleID: statement.text(3),
                createdAt: createdAt,
                isPinned: statement.bool(5),
                pinnedAt: statement.date(14),
                pinnedBy: statement.text(15),
                isConcealed: statement.bool(6),
                imageWidth: statement.integer(8),
                imageHeight: statement.integer(9),
                originDeviceID: statement.text(16),
                fileURLStrings: try? SelectionCoding.decodeFileURLStrings(statement.blob(13)),
                fileCount: statement.integer(17)
            )
        }
    }

#endif
