import SkrepkaCore
import SkrepkaIPC

/// What leads a row, decided from its document alone — the Linux side of the
/// macOS `ClipThumbnailView`.
enum PickerTile: Equatable {
    /// The entry's own picture, cover-cropped.
    case preview
    /// A fan of the first `layers` files' pictures, for a copy of several
    /// image files.
    case stack(layers: Int)
    /// An icon guessed from the file name's type.
    case file
    /// The kind's symbol, or the lock of a concealed entry.
    case symbol

    /// The tile `document` leads with.
    ///
    /// - Parameter document: The row's entry.
    init(_ document: ClipDocument) {
        let kind = ClipKind(rawValue: document.kind)
        let count = Self.badgeCount(document)
        if document.hasPreview, !document.isConcealed, count == nil {
            self = .preview
        } else if document.hasPreview, let count, kind == .imageFile {
            self = .stack(layers: min(count, FileSelection.maximumStackedIcons))
        } else if !document.isConcealed, kind == .file {
            self = .file
        } else {
            self = .symbol
        }
    }

    /// The tile `document` leads with, given what its pictures came back as.
    ///
    /// A stack none of whose layers came back with a picture draws the kind's
    /// symbol, at a text row's height, as the macOS row does for a selection
    /// it has no icons for; ``PickerRowView`` lays the count over it either
    /// way. A layer still pending keeps the stack's room.
    ///
    /// - Parameters:
    ///   - document: The row's entry.
    ///   - requests: The answers the daemon has given so far.
    init(_ document: ClipDocument, requests: PreviewRequests) {
        self.init(document)
        let layers = targets(hash: document.contentHash)
        if case .stack = self, layers.allSatisfy({ requests.hasFailed($0.key) }) {
            self = .symbol
        }
    }

    /// Where one layer's picture stands.
    enum Layer<Picture> {
        /// Not answered yet, or about to be asked for again.
        case pending
        /// Answered without a picture this process can draw.
        case failed
        /// Ready to draw.
        case loaded(Picture)
    }

    /// The pictures a tile draws out of its layers.
    ///
    /// Layers behind a pending one are held back: drawing them would reshuffle
    /// the stack when it arrives, as the answers come in any order. A failed one
    /// is never coming, so the layers behind it close the gap.
    ///
    /// - Parameter layers: One slot per layer, front first.
    /// - Returns: The loaded pictures before the first pending layer, in order.
    static func frontRun<Picture>(_ layers: [Layer<Picture>]) -> [Picture] {
        layers.prefix { layer in
            if case .pending = layer { false } else { true }
        }.compactMap { layer in
            if case .loaded(let picture) = layer { picture } else { nil }
        }
    }

    /// The number the tile's corner badge shows.
    ///
    /// - Parameter document: The row's entry.
    /// - Returns: How many files it holds, or nil for a concealed entry, a
    ///   single file, and anything that is not on disk.
    static func badgeCount(_ document: ClipDocument) -> Int? {
        guard !document.isConcealed, let count = document.fileCount, count > 1,
            ClipKind(rawValue: document.kind)?.isFileSystemEntry == true
        else { return nil }
        return count
    }

    /// Whether the row takes the taller height pictures need.
    var isImageRow: Bool {
        switch self {
        case .preview, .stack: true
        case .file, .symbol: false
        }
    }

    /// The pictures this tile draws, front first.
    ///
    /// - Parameter hash: The entry's content hash.
    /// - Returns: What to ask the daemon for; empty for an icon tile.
    func targets(hash: String) -> [PreviewTarget] {
        switch self {
        case .preview: [PreviewTarget(hash: hash)]
        case .stack(let layers): (0..<layers).map { PreviewTarget(hash: hash, layer: UInt32($0)) }
        case .file, .symbol: []
        }
    }
}

/// Spelled out so that parameterised tests can pass layers as arguments.
extension PickerTile.Layer: Sendable where Picture: Sendable {}
