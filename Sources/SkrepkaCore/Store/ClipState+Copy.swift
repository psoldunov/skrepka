import Foundation
import SkrepkaSync

extension ClipState {
    /// The row a copy made on this device would make by itself.
    ///
    /// - Parameter imageSize: the picture's size, as measured by whoever read it.
    init(_ item: ClipItem, imageSize: ClipItem.ImageSize?, originDeviceID: SyncDeviceID?) {
        self.init(
            kind: item.kind.rawValue,
            text: item.text,
            sourceBundleID: item.sourceBundleID,
            createdAt: item.createdAt,
            isPinned: item.isPinned,
            pinnedAt: nil,
            pinnedBy: nil,
            isConcealed: item.isConcealed,
            imageWidth: imageSize?.width,
            imageHeight: imageSize?.height,
            originDeviceID: originDeviceID?.hex,
            fileURLStrings: item.fileURLs.isEmpty ? nil : item.fileURLs.map(\.absoluteString),
            fileCount: nil
        )
    }
}

extension ClipSummary {
    /// The picker's view of a stored row, including its retention clock.
    /// - Parameters:
    ///   - id: The local row identity.
    ///   - clip: The stored state to project.
    ///   - byteCount: The locally measured content size.
    ///   - hasThumbnail: Whether a rendered preview is stored.
    ///   - hasStackIcons: Whether file icons are stored.
    init(id: UUID, clip: ClipState, byteCount: Int?, hasThumbnail: Bool, hasStackIcons: Bool) {
        let imageSize: ClipItem.ImageSize? =
            if let width = clip.imageWidth, let height = clip.imageHeight {
                ClipItem.ImageSize(width: width, height: height)
            } else {
                nil
            }
        self.init(
            id: id,
            kind: ClipKind(rawValue: clip.kind) ?? .text,
            text: clip.text,
            sourceBundleID: clip.sourceBundleID,
            createdAt: clip.createdAt,
            isPinned: clip.isPinned,
            isConcealed: clip.isConcealed,
            imageSize: imageSize,
            byteCount: byteCount,
            fileCount: clip.fileURLStrings?.count ?? clip.fileCount ?? 0,
            hasThumbnail: hasThumbnail,
            hasStackIcons: hasStackIcons,
            pinnedAt: clip.pinnedAt
        )
    }
}
