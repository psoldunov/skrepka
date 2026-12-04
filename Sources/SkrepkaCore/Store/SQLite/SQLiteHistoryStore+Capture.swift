// The capture path, split from SQLiteHistoryStore.swift for the reason
// HistoryStore+Capture.swift is split from HistoryStore.swift: what a new
// clipping does to the store is one story, and it is long enough to tell on its
// own. Fenced to Linux with the rest of this directory (D-3).
#if os(Linux)

    import Foundation
    import Logging
    import SkrepkaSync

    extension SQLiteHistoryStore {
        /// Stores a newly captured item, collapsing a repeat copy onto the entry it
        /// duplicates rather than adding a second row.
        ///
        /// No thumbnail is rendered or stored: this process links no image
        /// decoder. A picture row carries its dimensions, and a copied picture
        /// file arrives already called `.imageFile` by ``ImageFileProbe``;
        /// `skrepka-gui` decodes the picture itself when it draws the row.
        @discardableResult
        public func capture(_ item: ClipItem) -> Bool {
            do {
                try database.transaction {
                    let tombstone = try captureTombstone(contentHash: item.contentHash)
                    let createdAt = CaptureTimestamp.createdAt(item.createdAt, after: tombstone, now: Date())
                    if let existing = try clipRow(contentHash: item.contentHash) {
                        try database.run(
                            """
                            UPDATE clip SET created_at = ?, source_bundle_id = ?,
                                is_concealed = MAX(is_concealed, ?) WHERE id = ?
                            """,
                            [
                                .value(createdAt),
                                .value(item.sourceBundleID ?? existing.sourceBundleID),
                                .value(item.isConcealed),
                                .value(existing.id),
                            ]
                        )
                        try relistFiles(of: item, onto: existing)
                        try relabelPicture(from: item, onto: existing)
                        return
                    }
                    let row = SQLiteClipRow.make(
                        from: item, createdAt: createdAt, originDeviceID: localDeviceID?.hex)
                    try insert(row, representations: SQLiteRepresentationMapping.rows(from: item.payload))
                }
                try applyRetention()
                return true
            } catch {
                SkrepkaLog.store.error("Failed to store clipboard entry: \(error.localizedDescription)")
                return false
            }
        }

        /// Looks up the deletion of this copy by hash, ignoring malformed records.
        private func captureTombstone(contentHash: String) throws -> Tombstone? {
            var tombstone: Tombstone?
            try database.query(
                "SELECT deleted_at, device_id FROM tombstone WHERE content_hash = ?",
                [.value(contentHash)]
            ) { row in
                guard let deletedAt = row.date(0),
                    let deviceID = SQLiteClipMapping.deviceID(row.text(1))
                else { return }
                tombstone = Tombstone(contentHash: contentHash, deletedAt: deletedAt, deviceID: deviceID)
            }
            return tombstone
        }

        /// Relists the files a repeat copy proves the entry holds, and renames it
        /// from them.
        ///
        /// The counterpart of `HistoryStore.backfillFiles(from:into:)`, written
        /// as its own statement rather than folded into the `UPDATE` above
        /// because it applies to file entries alone: a repeat copy of text has no
        /// file list to write and must not have its text rewritten.
        ///
        /// Landing here proves this copy holds the same files the row does — the
        /// hash covers every one of them, see
        /// ``ClipItem/hash(kind:text:payload:fileURLs:)`` — so the list and the
        /// name it is built from are written together. A row that predates the
        /// column, or was stored when only the first file was kept, is corrected
        /// by the next copy of the same selection.
        private func relistFiles(of item: ClipItem, onto existing: SQLiteClipRow) throws {
            guard item.kind.isFileSystemEntry, !item.fileURLs.isEmpty else { return }
            let encoded = try SelectionCoding.encode(
                fileURLStrings: item.fileURLs.map(\.absoluteString)
            )
            try database.run(
                "UPDATE clip SET file_urls = ?, \"text\" = ? WHERE id = ?",
                [.value(encoded), .value(item.text), .value(existing.id)]
            )
        }

        /// Calls a file row an image file when a repeat copy found it to be one.
        ///
        /// What corrects a picture copied before Linux told pictures apart, the
        /// next time it is copied — the counterpart of the Mac store writing a
        /// refined kind onto a row it already has. Only ever `.file` to
        /// `.imageFile`, never back: a re-copy that could not read the file says
        /// nothing about what it was. Dimensions the row already knows are kept.
        private func relabelPicture(from item: ClipItem, onto existing: SQLiteClipRow) throws {
            guard item.kind == .imageFile, existing.kindRaw == ClipKind.file.rawValue else { return }
            try database.run(
                """
                UPDATE clip SET kind_raw = ?,
                    image_width = COALESCE(image_width, ?),
                    image_height = COALESCE(image_height, ?)
                WHERE id = ?
                """,
                [
                    .value(ClipKind.imageFile.rawValue),
                    .value(item.imageSize?.width),
                    .value(item.imageSize?.height),
                    .value(existing.id),
                ]
            )
        }
    }

#endif
