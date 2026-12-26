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

        /// The row a peer pushed.
        ///
        /// Always as another device's row, whatever origin it claims: the claim
        /// is the sender's, and believing it would write the sender's file paths
        /// here.
        /// - Parameters:
        ///   - meta: the peer's description. A kind this build does not know
        ///     reads as text.
        ///   - payloads: the bytes that came with it, by wire representation.
        public init(pushed meta: SyncClipMeta, payloads: [RepresentationKey: Data]) {
            self.init(
                kind: ClipKind(rawValue: meta.kind) ?? .text,
                contents: ClipContents(
                    payload: ClipPayload(representations: RepresentationKeyMap.utiKeyed(payloads)),
                    fileURLs: []
                ),
                text: meta.preview,
                contentHash: meta.contentHash,
                isForeign: true
            )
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
        let items: [ClipPayload] =
            switch style {
            case .plainText: Self.textItems(row.plainText)
            case .rich where isFileCopy && row.isForeign: Self.receivedItems(row, writeFiles: writeFiles)
            case .rich: Self.storedItems(row)
            }
        guard let head = items.first else { return nil }
        self.items = items
        replacesRow =
            isFileCopy
            ? row.isForeign || style == .plainText
            : Self.kindCapturedOnLinux(head) != row.kind
    }

    /// What Linux would capture the item as: only the types it has a name for
    /// reach its clipboard, so a link comes back as text.
    private static func kindCapturedOnLinux(_ item: ClipPayload) -> ClipKind? {
        CaptureRules.kind(
            for: ClipPayload(
                representations: item.representations.filter {
                    RepresentationKeyMap.canonical(forUTI: $0.key) != nil
                }))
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
    /// More bytes than one character of a real file name takes; the longest
    /// emoji sequences take 35.
    private static let widestCharacter = 64

    /// What a plain paste writes: the files' names, the text that was copied,
    /// or the row's own text when no text was stored beside its markup.
    fileprivate var plainText: Data? {
        if kind.isFileSystemEntry { return fileNames.map { Data($0.utf8) } }
        if let copied = contents.payload.data(forType: PasteboardType.string), !copied.isEmpty {
            return copied
        }
        return wholeText.map { Data($0.utf8) }
    }

    /// The row's files by name, one per line, from whichever source names the
    /// most. Any of them may fall short: the preview is cut, a Mac sends one
    /// file reference for a whole selection, and a bundle holds no folders.
    private var fileNames: String? {
        if !isForeign, !contents.fileURLs.isEmpty { return PastePlan.names(of: contents.fileURLs) }
        let held = contents.payload.representations
        let bundled = ForeignFileGuard.bundle(in: held).map { SafeFileName.names(for: $0.files.map(\.name)) }
        let referenced = ForeignFileGuard.names(from: held[PasteboardType.fileURL])
        let names = [referenced, previewedNames].reduce(bundled ?? []) { $1.count > $0.count ? $1 : $0 }
        return names.isEmpty ? nil : names.joined(separator: "\n")
    }

    /// The names in ``text``, less a last one the sender may have cut: a cut
    /// preview ends within a character of the limit.
    private var previewedNames: [String] {
        let names = text.split(separator: "\n").map(String.init)
        let mayBeCut = isForeign && text.utf8.count > SyncLimits.previewByteLimit - Self.widestCharacter
        return mayBeCut ? names.dropLast() : names
    }

    /// ``text`` when it is known to be all of it, otherwise nil. Not for a
    /// foreign file row, whose hash does not cover its names.
    ///
    /// A peer's preview does not say whether it was cut. Text, rich text and
    /// links are identified by a hash of their text, so a preview that hashes
    /// to the row's identity is whole.
    fileprivate var wholeText: String? {
        guard !text.isEmpty else { return nil }
        guard isForeign else { return text }
        let hash = ClipItem.hash(
            kind: kind, text: text, payload: ClipPayload(representations: [:]), fileURLs: [])
        return contentHash == hash ? text : nil
    }
}
