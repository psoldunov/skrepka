// The capture path, split from SQLiteHistoryStore.swift for the reason
// HistoryStore+Capture.swift is split from HistoryStore.swift. Fenced to Linux
// with the rest of this directory (D-3).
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
        ///
        /// `.file` is what the capture rules call any file, and what
        /// the probe leaves when it could not look.
        /// - Parameter item: The captured clipboard content to store.
        /// - Returns: Whether persistence succeeded.
        @discardableResult
        public func capture(_ item: ClipItem) -> Bool {
            guard
                HistoryRules.admitsLocalCopy(
                    createdAt: item.createdAt, clearedAt: lastClearedAt, now: Date()
                )
            else { return false }
            do {
                try writeHistory {
                    let held = try clipRow(contentHash: item.contentHash)
                    let clip = HistoryRules.copied(
                        ClipState(item, imageSize: item.imageSize, originDeviceID: localDeviceID),
                        provenKind: item.kind == .file ? nil : item.kind.rawValue,
                        onto: held?.clip,
                        deletion: try tombstone(for: item.contentHash),
                        now: Date()
                    )
                    if let held {
                        try update(held.id, to: clip)
                    } else {
                        try insert(
                            SQLiteClipRow(id: item.id, contentHash: item.contentHash, clip: clip),
                            representations: SQLiteRepresentationMapping.rows(from: item.payload))
                    }
                }
                try sweepRetention()
                return true
            } catch {
                SkrepkaLog.store.error("Failed to store clipboard entry: \(error.localizedDescription)")
                return false
            }
        }
    }

#endif
