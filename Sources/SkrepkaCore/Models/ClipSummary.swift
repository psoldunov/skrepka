import Foundation

/// A history row without its payload, and without its picture.
///
/// The store holds one of these per entry the retention cap allows and the
/// picker draws about twenty, so a summary carries only what a row needs to be
/// listed, ranked and measured. The full ``ClipPayload`` of an image entry can
/// be tens of megabytes and stays in the store until the entry is pasted; the
/// thumbnail is smaller but there is one per picture, so it stays there too and
/// is read by id when a row draws. ``hasThumbnail`` is the part the list needs —
/// it decides the row's height and whether to ask for the bytes at all.
public struct ClipSummary: Identifiable, Sendable, Hashable {
    public let id: UUID
    public let kind: ClipKind
    public let text: String
    public let sourceBundleID: String?
    public let createdAt: Date
    public let isPinned: Bool
    /// Last pin change, used by retention without changing the picker order.
    public let pinnedAt: Date?
    public let isConcealed: Bool
    public let imageSize: ClipItem.ImageSize?
    /// Size of the copied content, when one could be measured.
    ///
    /// Measured on the machine that made the copy and never sent to a peer — a
    /// file's size describes a path only that machine has. A row learned from a
    /// peer therefore has none, exactly as it has no thumbnail.
    public let byteCount: Int?
    /// How many files the entry holds — 3 for a copy of three files, 1 for a
    /// copy of one, and 0 for anything that is not a file.
    ///
    /// Zero also for a file entry stored before Skrepka kept more than the first
    /// file, which is why the row asks ``fileCount`` for a *count* and never for
    /// "is this a file": ``ClipKind/isFileSystemEntry`` answers that, and an old
    /// row still holds its one file whatever this says.
    public let fileCount: Int
    /// Whether the store holds a rendered preview for this entry.
    ///
    /// Not the same question as "is this an image": an entry learned from a peer
    /// carries the picture's dimensions and none of its bytes, so it has an
    /// ``imageSize`` and no thumbnail.
    public let hasThumbnail: Bool
    /// Whether the store holds a stack of file icons for this entry — one
    /// picture per file, for a row that holds several and draws them piled
    /// instead of previewing the first alone.
    ///
    /// A flag rather than the pictures, for the reason this whole type carries
    /// none: three icons on every file row is three pictures per row resident
    /// for as long as the summary is, and file rows are the ones a "select all,
    /// copy" habit makes numerous. The bytes are read by id when a row draws —
    /// see `ThumbnailCache`.
    ///
    /// False for a row stored before stacks existed, and false on Linux, where
    /// nothing can render one yet.
    public let hasStackIcons: Bool

    /// Creates a payload-free history row for listing and retention.
    /// - Parameters:
    ///   - id: The local row identity.
    ///   - kind: The content kind.
    ///   - text: The copied text or file names.
    ///   - sourceBundleID: The originating application, when known.
    ///   - createdAt: The most recent copy time, used for list order.
    ///   - isPinned: Whether retention exempts the row.
    ///   - isConcealed: Whether the row hides sensitive content.
    ///   - imageSize: The image dimensions, when known.
    ///   - byteCount: The locally measured content size.
    ///   - fileCount: The number of copied files.
    ///   - hasThumbnail: Whether a rendered preview is stored.
    ///   - hasStackIcons: Whether file icons are stored.
    ///   - pinnedAt: The recorded pin timestamp, or nil when none is stored.
    public init(
        id: UUID,
        kind: ClipKind,
        text: String,
        sourceBundleID: String?,
        createdAt: Date,
        isPinned: Bool,
        isConcealed: Bool,
        imageSize: ClipItem.ImageSize?,
        byteCount: Int?,
        fileCount: Int = 0,
        hasThumbnail: Bool,
        hasStackIcons: Bool = false,
        pinnedAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.sourceBundleID = sourceBundleID
        self.createdAt = createdAt
        self.isPinned = isPinned
        self.pinnedAt = pinnedAt
        self.isConcealed = isConcealed
        self.imageSize = imageSize
        self.byteCount = byteCount
        self.fileCount = fileCount
        self.hasThumbnail = hasThumbnail
        self.hasStackIcons = hasStackIcons
    }

    /// How many lines of ``text`` have something on them, at least 1, ending one
    /// wherever `Character.isNewline` would. For a file entry that counts names,
    /// so a row never shows it there.
    ///
    /// Scans the whole text, which can be tens of megabytes: ask once, and only
    /// for a row that is shown. By scalar, because finding the characters of a
    /// long text takes many times longer.
    public var lineCount: Int {
        guard !isConcealed else { return 1 }
        var count = 0
        var isInLine = false
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0A...0x0D, 0x85, 0x2028, 0x2029:
                isInLine = false
            default:
                if !isInLine { count += 1 }
                isInLine = true
            }
        }
        return max(1, count)
    }

    /// Single-line preview, masked when the entry came from a password manager.
    ///
    /// An image has no text to collapse, so it is labelled by its dimensions.
    ///
    /// A copy of several files is a list of names, and a list wants commas: the
    /// plain collapse joins lines with spaces, which ran three file names into
    /// one long string that read like a single absurd file name.
    public var previewText: String {
        guard !isConcealed else { return PreviewText.concealedMask }
        let separator = kind.isFileSystemEntry ? ", " : " "
        if let collapsed = PreviewText.collapsed(text, separator: separator) { return collapsed }
        if kind == .image, let imageSize { return imageSize.description }
        return kind.displayName
    }

    /// Whether this entry is a picture, for counting and for anything that
    /// treats pictures as a group.
    ///
    /// Not the image kinds alone: a picture whose file the disk would not
    /// describe stays a `.file`, and counting by kind alone reported zero Images
    /// for a history full of them. Not ``ClipKind/canPreview`` either — that
    /// admits every `.file`, so a copied text document would count. A thumbnail
    /// is the honest signal for the rest: one exists only where something
    /// decoded to a picture.
    public var isPicture: Bool {
        kind == .image || kind == .imageFile || hasThumbnail
    }
}
