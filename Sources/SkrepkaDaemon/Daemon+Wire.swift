import Foundation
import SkrepkaCore
import SkrepkaSync

extension Daemon {
    /// Describes the captured item at its persisted version for the given sync identity.
    func meta(for item: ClipItem, createdAt: Date, originDeviceID: SyncDeviceID) -> SyncClipMeta {
        let representations = item.payload.representations.compactMap { type, data in
            RepresentationKeyMap.key(forUTI: type)
                .map { RepresentationDescriptor(key: $0, byteCount: data.count) }
        }
        return SyncClipMeta(
            contentHash: item.contentHash,
            kind: item.kind.rawValue,
            preview: item.text,
            createdAt: createdAt,
            isPinned: LWWRegister(
                value: item.isPinned,
                timestamp: createdAt,
                deviceID: originDeviceID
            ),
            isConcealed: item.isConcealed,
            imageWidth: item.imageSize?.width,
            imageHeight: item.imageSize?.height,
            sourceBundleID: item.sourceBundleID,
            originDeviceID: originDeviceID,
            representations: representations,
            fileCount: item.fileURLs.isEmpty ? nil : item.fileURLs.count
        )
    }

    /// Pasteboard-keyed bytes as wire-keyed bytes.
    ///
    /// A type with no canonical media type is dropped rather than renamed:
    /// `RepresentationKeyMap` refusing to name it means no peer could read
    /// those bytes anyway.
    static func wirePayloads(_ item: ClipItem) -> [RepresentationKey: Data] {
        var wire: [RepresentationKey: Data] = [:]
        for (type, data) in item.payload.representations {
            guard let key = RepresentationKeyMap.key(forUTI: type) else { continue }
            wire[key] = data
        }
        return wire
    }
}
