import Foundation

/// The facts one history row is drawn from, and everything the picker decides
/// about it: what leads it, how tall it is, its count badge and its subtitle.
///
/// SwiftUI and GTK draw the answers. The Mac fills the facts in from a
/// ``ClipSummary``, Linux from the daemon's document.
public struct PickerRow: Equatable, Sendable {
    /// The entry's kind as stored. A string, because a daemon newer than this
    /// build may name a kind it has never heard of.
    let kindName: String
    let isConcealed: Bool
    let fileCount: Int
    /// The name of the entry's first file; read for file entries alone.
    let fileName: String
    let imageSize: ClipItem.ImageSize?
    let byteCount: Int?
    let lineCount: Int?
    let filesStatus: SyncedFilesStatus?
    let sourceApp: String?
    /// Whether there is a picture of the entry to draw.
    let hasPreview: Bool
    /// Whether there is a picture of each of the entry's first files to pile up.
    let hasStack: Bool

    public init(
        kindName: String,
        isConcealed: Bool = false,
        fileCount: Int = 0,
        fileName: String = "",
        imageSize: ClipItem.ImageSize? = nil,
        byteCount: Int? = nil,
        lineCount: Int? = nil,
        filesStatus: SyncedFilesStatus? = nil,
        sourceApp: String? = nil,
        hasPreview: Bool = false,
        hasStack: Bool = false
    ) {
        self.kindName = kindName
        self.isConcealed = isConcealed
        self.fileCount = fileCount
        self.fileName = fileName
        self.imageSize = imageSize
        self.byteCount = byteCount
        self.lineCount = lineCount
        self.filesStatus = filesStatus
        self.sourceApp = sourceApp
        self.hasPreview = hasPreview
        self.hasStack = hasStack
    }

    // MARK: - The leading visual

    /// What leads a row.
    public enum Visual: Equatable, Sendable {
        /// The entry's own picture, cropped to fill a landscape tile.
        case preview
        /// The pictures of the first `layers` files, piled up.
        case stack(layers: Int)
        /// The system's icon for a file of this name.
        case fileIcon(name: String)
        /// The kind's symbol; nil for a kind this build does not know.
        case symbol(ClipKind?)
        /// The lock of an entry from a password manager.
        case lock
    }

    /// What leads the row: the most telling picture there is of it. A pile of
    /// several files says more than the first of them, and a file's own icon
    /// more than a generic document.
    public var visual: Visual {
        if isConcealed { return .lock }
        if hasStack, holdsSeveralFiles {
            return .stack(layers: min(fileCount, FileSelection.maximumStackedIcons))
        }
        if hasPreview { return .preview }
        return kind == .file ? .fileIcon(name: fileName) : .symbol(kind)
    }

    /// Whether the row takes the taller height a picture needs.
    public var isTall: Bool {
        switch visual {
        case .preview, .stack: true
        case .fileIcon, .symbol, .lock: false
        }
    }

    /// The number in the visual's corner: how many files a copy of several
    /// holds. Shown beside a stack too, which is three layers however many
    /// there are.
    public var badge: Int? { holdsSeveralFiles && !isConcealed ? fileCount : nil }

    // MARK: - The words

    /// What the row calls the entry: "Image", or "3 Images" for a copy of
    /// several.
    public var typeLabel: String {
        guard let kind else { return kindName.prefix(1).uppercased() + kindName.dropFirst() }
        return holdsSeveralFiles ? "\(fileCount) \(kind.pluralDisplayName)" : kind.displayName
    }

    /// "Image · 1402 × 578 · 2.4 MB · Preview · 10 seconds ago", leaving out
    /// what is not known, would mislead, or would give a concealed entry away.
    ///
    /// Dimensions describe one picture, so a copy of several has none. A file
    /// entry's lines are its files' names, which ``typeLabel`` counts already.
    ///
    /// - Parameters:
    ///   - age: How long ago the entry was copied, in words.
    ///   - formatBytes: Turns a byte count into the platform's words.
    /// - Returns: The parts, joined.
    public func subtitle(age: String, formatBytes: (Int) -> String) -> String {
        let details: [String?] =
            isConcealed
            ? []
            : [
                filesStatus?.rowNote,
                fileCount > 1 ? nil : imageSize?.description,
                byteCount.map(formatBytes),
                lineCount.flatMap { $0 > 1 && !isFile ? "\($0) lines" : nil },
            ]
        return ([typeLabel] + details + [sourceApp, age]).compactMap { $0 }.joined(separator: " · ")
    }

    private var kind: ClipKind? { ClipKind(rawValue: kindName) }
    private var isFile: Bool { kind?.isFileSystemEntry == true }
    private var holdsSeveralFiles: Bool { isFile && fileCount > 1 }
}

extension PickerRow {
    /// The row of an entry in this process's own store.
    ///
    /// - Parameters:
    ///   - item: The entry.
    ///   - lineCount: ``ClipSummary/lineCount``, which costs too much to ask for here.
    ///   - filesStatus: Whether a synced file entry's files came.
    ///   - sourceApp: The name of the app it was copied from.
    public init(
        _ item: ClipSummary,
        lineCount: Int? = nil,
        filesStatus: SyncedFilesStatus? = nil,
        sourceApp: String? = nil
    ) {
        let isFile = item.kind.isFileSystemEntry
        self.init(
            kindName: item.kind.rawValue,
            isConcealed: item.isConcealed,
            fileCount: item.fileCount,
            fileName: isFile ? String(item.text.prefix { !$0.isNewline }) : "",
            imageSize: item.imageSize,
            byteCount: item.byteCount,
            lineCount: lineCount,
            filesStatus: filesStatus,
            sourceApp: sourceApp,
            hasPreview: item.hasThumbnail,
            hasStack: item.hasStackIcons
        )
    }
}
