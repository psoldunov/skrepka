import Foundation
import SkrepkaSync

#if canImport(os)
    import os
#else
    import Logging
#endif

/// What a history row puts on the clipboard.
///
/// Each platform only spells ``items``: the Mac as pasteboard items, Linux as
/// selection targets. The rules are all here:
///
/// - A path from another device is never written. A file row recorded there
///   pastes as local copies of its files, or as their names when it brought
///   none.
/// - Text a peer may have cut short is never written as if it were whole.
/// - A link carries its URL as text, which is the only form Linux can paste.
/// - A plain paste is the row's text, or the names of its files.
public struct PastePlan: Sendable, Hashable {
    /// A row as the store holds it, or as a peer pushed it.
    public struct Row: Sendable {
        let kind: ClipKind
        let contents: ClipContents
        let text: String
        public let contentHash: String
        public let isForeign: Bool

        /// - Parameters:
        ///   - text: the row's text. Whole for a row recorded here; for a
        ///     foreign one it is the preview, which its sender cuts at
        ///     `SyncLimits.previewByteLimit`.
        ///   - isForeign: whether another device recorded the row.
        public init(
            kind: ClipKind,
            contents: ClipContents,
            text: String,
            contentHash: String,
            isForeign: Bool
        ) {
            self.kind = kind
            self.contents = contents
            self.text = text
            self.contentHash = contentHash
            self.isForeign = isForeign
        }
    }

    /// One payload per item, never empty. The first holds everything but the
    /// second and later files, which have an item each.
    public let items: [ClipPayload]
    /// Whether this is something other than the row, so that capturing it back
    /// would add a second row rather than find the first.
    public let replacesRow: Bool

    /// Plans one paste, or returns nil when the row has nothing to write.
    ///
    /// - Parameter writeFiles: writes a foreign row's files to this device and
    ///   returns where. Called at most once, and blocks for as long as the
    ///   disk does. The row pastes its files' names when this throws or
    ///   returns no file.
    public init?(
        _ row: Row,
        style: PasteStyle,
        writeFiles: (FileBundle) throws -> [URL]
    ) {
        let isFileCopy = row.kind.isFileSystemEntry
        items =
            switch style {
            case .plainText: Self.textItems(row.plainText)
            case .rich where isFileCopy && row.isForeign: Self.receivedItems(row, writeFiles: writeFiles)
            case .rich: Self.storedItems(row)
            }
        replacesRow = row.kind == .link || (isFileCopy && (row.isForeign || style == .plainText))
        if items.isEmpty { return nil }
    }

    private static func textItems(_ text: Data?) -> [ClipPayload] {
        text.map { [ClipPayload(representations: [PasteboardType.string: $0])] } ?? []
    }

    /// The row as it was copied, without the bundle kept for sync.
    private static func storedItems(_ row: Row) -> [ClipPayload] {
        var held = row.contents.payload.representations
            .filter { $0.key != FileBundle.storageType && !$0.value.isEmpty }
        if row.isForeign { held = ForeignFileGuard.withoutFileReferences(held) }
        if held[PasteboardType.string] == nil, row.kind == .link || held.isEmpty {
            held[PasteboardType.string] = row.wholeText.map { Data($0.utf8) }
        }
        let others = row.isForeign ? [] : row.contents.additionalFileURLs
        return (held.isEmpty ? [] : [ClipPayload(representations: held)]) + others.map(fileItem)
    }

    private static func receivedItems(
        _ row: Row,
        writeFiles: (FileBundle) throws -> [URL]
    ) -> [ClipPayload] {
        guard let bundle = ForeignFileGuard.bundle(in: row.contents.payload.representations) else {
            return textItems(row.plainText)
        }
        do {
            let urls = try writeFiles(bundle)
            guard let first = urls.first else { return textItems(row.plainText) }
            var head = fileItem(first).representations
            head[PasteboardType.string] = Data(names(of: urls).utf8)
            if let picture = bundle.singleImage { head[picture.type.storageType] = picture.bytes }
            return [ClipPayload(representations: head)] + urls.dropFirst().map(fileItem)
        } catch {
            SkrepkaLog.sync.error(
                "Could not write received files; pasting their names: \(String(describing: error))")
            return textItems(row.plainText)
        }
    }

    private static func fileItem(_ url: URL) -> ClipPayload {
        ClipPayload(representations: [PasteboardType.fileURL: Data(url.absoluteString.utf8)])
    }

    fileprivate static func names(of files: [URL]) -> String {
        files.map(CaptureRules.displayName(ofFileAt:)).joined(separator: "\n")
    }
}

// MARK: - A row's text

extension PastePlan.Row {
    /// The longest name a file can have, in bytes, on the file systems either
    /// platform uses.
    private static let longestFileName = 255

    /// What a plain paste writes: the files' names, the text that was copied,
    /// or the row's own text when no text was stored beside its markup.
    fileprivate var plainText: Data? {
        if kind.isFileSystemEntry { return fileNames.map { Data($0.utf8) } }
        if let copied = contents.payload.data(forType: PasteboardType.string), !copied.isEmpty {
            return copied
        }
        return wholeText.map { Data($0.utf8) }
    }

    private var fileNames: String? {
        if !isForeign, !contents.fileURLs.isEmpty { return PastePlan.names(of: contents.fileURLs) }
        return wholeText
            ?? ForeignFileGuard.names(from: contents.payload.data(forType: PasteboardType.fileURL))
    }

    /// ``text`` when it is known to be all of it, otherwise nil.
    ///
    /// A peer's preview does not say whether it was cut. Text, rich text and
    /// links are identified by a hash of their text, so a preview that hashes
    /// to the row's identity is whole. A file row's names are not in its hash;
    /// they are whole when one more name would still have fitted.
    fileprivate var wholeText: String? {
        guard !text.isEmpty else { return nil }
        guard isForeign else { return text }
        let isWhole =
            kind.isFileSystemEntry
            ? text.utf8.count <= SyncLimits.previewByteLimit - Self.longestFileName
            : contentHash
                == ClipItem.hash(
                    kind: kind, text: text, payload: ClipPayload(representations: [:]), fileURLs: [])
        return isWhole ? text : nil
    }
}
