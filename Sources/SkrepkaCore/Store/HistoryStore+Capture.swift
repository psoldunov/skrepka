// The capture path, split from HistoryStore.swift: what a new clipping does to
// the store, from the off-actor detail pass to the row it lands on. Linux
// captures through the SQLite conformance in `Store/SQLite/` (D-3, D-9).
#if canImport(SwiftData)

    import Foundation
    import SkrepkaSync
    import SwiftData
    import os

    extension HistoryStore {
        /// Stores a newly captured item, collapsing a repeat copy onto the entry it
        /// duplicates rather than adding a second row.
        ///
        /// Asynchronous because reading what a row needs off the copied thing —
        /// its preview, its size, whether it is a folder — belongs off this actor,
        /// see ``ThumbnailRenderer``. File detail work can overlap other
        /// captures. Persistence starts after the renderer returns if the task
        /// is still active.
        @discardableResult
        public func capture(_ item: ClipItem) async -> Bool {
            let renderer = item.kind.isFileSystemEntry ? fileCaptureRenderer : thumbnailRenderer
            let details = await renderer.details(for: item)
            guard !Task.isCancelled else { return false }
            return capture(item, details: details)
        }

        /// ``capture(_:)`` for a file copy whose files must not be opened. The
        /// row is the one a copy of files gone since makes: a file's icon and
        /// names, with no picture or size until a repeat copy reads them.
        package func captureUnread(_ item: ClipItem) -> Bool {
            capture(item, details: ClipDetails(kind: nil, preview: nil, stackIcons: nil, byteCount: nil))
        }

        /// Persists prepared local content unless it predates the last clear.
        /// - Parameters:
        ///   - item: The original copy, with its capture timestamp.
        ///   - details: The rendered file and preview details.
        /// - Returns: Whether the copy was stored.
        ///
        /// Only the preview step decodes a picture, so its measured pixel size
        /// takes precedence over the size reported by the copy.
        ///
        /// The list is maintained by delta. A mutation that throws before
        /// publishing leaves `items` describing a store that has moved on, so
        /// a failed save rolls back and rebuilds the list through `reload()`.
        /// Without the rollback the refused row would stay staged in
        /// `mainContext`, which the list reads and autosave may commit.
        private func capture(_ item: ClipItem, details: ClipDetails) -> Bool {
            guard
                HistoryRules.admitsLocalCopy(
                    createdAt: item.createdAt, clearedAt: lastClearedAt, now: Date()
                )
            else { return false }
            do {
                let existing = try recordMatching(contentHash: item.contentHash)
                let held = existing.map(ClipRecordMapping.clip(from:))
                let clip = HistoryRules.copied(
                    ClipState(
                        item,
                        imageSize: details.preview?.pixelSize ?? item.imageSize,
                        originDeviceID: localDeviceID
                    ),
                    provenKind: details.kind?.rawValue,
                    onto: held,
                    deletion: try tombstone(for: item.contentHash),
                    now: Date()
                )
                let record: ClipRecord
                if let existing, let held {
                    record = existing
                    ClipRecordMapping.write(clip, over: held, to: record)
                    backfillDetails(details, into: record)
                } else {
                    record = try ClipRecordMapping.makeRecord(from: item, clip: clip, details: details)
                    context.insert(record)
                }
                try context.save()
                project(upserts: [ClipRecordMapping.summary(from: record, clip: clip)])
                sweepRetention()
                return true
            } catch {
                context.rollback()
                reload()
                SkrepkaLog.store.error("Failed to store clipboard entry: \(error.localizedDescription)")
                return false
            }
        }

        /// Writes what only this Mac measures onto the entry a repeat copy
        /// collapsed onto. What the copy says of the entry is
        /// ``SkrepkaSync/HistoryRules``'s to decide.
        ///
        /// A size already measured survives a copy that could not measure one, and
        /// a picture already drawn is never replaced: the row is a snapshot of the
        /// copy that made it.
        ///
        /// The stack is replaced, and cleared by a copy that made none. The hash
        /// covers the file *set* and not its order — see
        /// ``ClipItem/hash(selection:into:)`` — so this copy may lead with a
        /// different file, and old icons would picture the one the row used to
        /// lead with. Without a stack the row falls back to its preview and count.
        private func backfillDetails(_ details: ClipDetails, into record: ClipRecord) {
            record.byteCount = details.byteCount ?? record.byteCount
            if record.thumbnailData == nil { record.thumbnailData = details.preview?.thumbnail }
            record.stackIcons = details.stackIcons
        }
    }

#endif
