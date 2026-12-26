import Foundation

/// A stored clip as ``HistoryRules`` reads and rewrites it: everything a row
/// says, and neither its identity nor its bytes.
public struct ClipState: Sendable, Hashable {
    /// `ClipKind.rawValue`, a string for the reason ``SyncClipMeta/kind`` is.
    public var kind: String
    public var text: String
    public var sourceBundleID: String?
    public var createdAt: Date
    public var isPinned: Bool
    /// Nil until the pin is first written, here or by a peer.
    public var pinnedAt: Date?
    /// ``SyncDeviceID/hex`` of whoever wrote the pin. Always set on a row
    /// learned from a peer.
    public var pinnedBy: String?
    public var isConcealed: Bool
    public var imageWidth: Int?
    public var imageHeight: Int?
    /// ``SyncDeviceID/hex`` of the device that recorded the content; nil for a
    /// row recorded here before this device had an identity.
    public var originDeviceID: String?
    /// The files the clip holds, as paths on this device. Only a local copy
    /// writes them.
    public var fileURLStrings: [String]?
    /// How many files a peer said the clip holds.
    public var fileCount: Int?

    /// A clip as a store or a local copy describes it.
    public init(
        kind: String,
        text: String,
        sourceBundleID: String?,
        createdAt: Date,
        isPinned: Bool,
        pinnedAt: Date?,
        pinnedBy: String?,
        isConcealed: Bool,
        imageWidth: Int?,
        imageHeight: Int?,
        originDeviceID: String?,
        fileURLStrings: [String]?,
        fileCount: Int?
    ) {
        self.kind = kind
        self.text = text
        self.sourceBundleID = sourceBundleID
        self.createdAt = createdAt
        self.isPinned = isPinned
        self.pinnedAt = pinnedAt
        self.pinnedBy = pinnedBy
        self.isConcealed = isConcealed
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.originDeviceID = originDeviceID
        self.fileURLStrings = fileURLStrings
        self.fileCount = fileCount
    }

    /// The row a store writes for content it learns from a peer.
    public init(_ meta: SyncClipMeta) {
        self.init(
            kind: meta.kind,
            text: meta.preview,
            sourceBundleID: meta.sourceBundleID,
            createdAt: meta.createdAt,
            isPinned: meta.isPinned.value,
            pinnedAt: meta.isPinned.timestamp,
            pinnedBy: meta.isPinned.deviceID.hex,
            isConcealed: meta.isConcealed,
            imageWidth: meta.imageWidth,
            imageHeight: meta.imageHeight,
            originDeviceID: meta.originDeviceID.hex,
            fileURLStrings: nil,
            fileCount: meta.fileCount
        )
    }

    /// The row as a peer is offered it.
    ///
    /// - Parameters:
    ///   - representations: what this device holds bytes for.
    ///   - localDeviceID: stands in where the row names no device, or names one
    ///     that will not parse: this device is the one holding the content.
    public func meta(
        contentHash: String,
        representations: [RepresentationDescriptor],
        localDeviceID: SyncDeviceID
    ) -> SyncClipMeta {
        SyncClipMeta(
            contentHash: contentHash,
            kind: kind,
            preview: text,
            createdAt: createdAt,
            isPinned: pin(writtenBy: localDeviceID),
            isConcealed: isConcealed,
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            sourceBundleID: sourceBundleID,
            originDeviceID: originDeviceID.flatMap(SyncDeviceID.init(hex:)) ?? localDeviceID,
            representations: representations,
            fileCount: fileURLStrings?.count ?? fileCount
        )
    }

    /// The pin as a register, credited to `fallback` when the row names no
    /// author.
    ///
    /// A pinned row with no timestamp dates from before pins had one. Somebody
    /// chose that pin, so it takes ``createdAt`` and beats
    /// ``LWWRegister/neverPinned(on:)``.
    func pin(writtenBy fallback: SyncDeviceID) -> LWWRegister<Bool> {
        let author = pinnedBy.flatMap(SyncDeviceID.init(hex:)) ?? fallback
        guard isPinned || pinnedAt != nil else { return .neverPinned(on: author) }
        return LWWRegister(value: isPinned, timestamp: pinnedAt ?? createdAt, deviceID: author)
    }

    /// Whether another device recorded the row, so its file references name
    /// nothing on this one.
    ///
    /// A row naming this device is still foreign when it could have been
    /// learned from a peer claiming to be it: such a row has a pin author and
    /// never a file list. A pinned local row without a list also matches, which
    /// is the safe side. The file list alone decides while this device's
    /// identity is unknown.
    ///
    /// - Parameter localDeviceID: this device's ``SyncDeviceID/hex``, if known.
    public func isForeign(to localDeviceID: String?) -> Bool {
        guard let originDeviceID else { return false }
        guard let localDeviceID else { return fileURLStrings == nil }
        return originDeviceID != localDeviceID || (pinnedBy != nil && fileURLStrings == nil)
    }

    /// Whether the clip is a selection of several files, which no one picture
    /// describes.
    public var holdsSeveralFiles: Bool { (fileURLStrings?.count ?? fileCount ?? 0) > 1 }
}
