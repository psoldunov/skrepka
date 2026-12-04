import Foundation
import SkrepkaCore
import SkrepkaSync

extension Daemon {
    /// Describes the capture's payload for the given sync identity, using the
    /// stored timestamp, kind and file count. Returns nil if the capture cannot be pushed.
    func meta(for item: ClipItem, originDeviceID: SyncDeviceID) async -> SyncClipMeta? {
        guard let stored = await store.livePushSummary(for: item) else { return nil }
        let representations = item.payload.representations.compactMap { type, data in
            RepresentationKeyMap.key(forUTI: type)
                .map { RepresentationDescriptor(key: $0, byteCount: data.count) }
        }
        return SyncClipMeta(
            contentHash: item.contentHash,
            kind: stored.kind.rawValue,
            preview: item.text,
            createdAt: stored.createdAt,
            isPinned: LWWRegister(
                value: item.isPinned,
                timestamp: stored.createdAt,
                deviceID: originDeviceID
            ),
            isConcealed: item.isConcealed,
            imageWidth: item.imageSize?.width,
            imageHeight: item.imageSize?.height,
            sourceBundleID: item.sourceBundleID,
            originDeviceID: originDeviceID,
            representations: representations,
            fileCount: stored.fileCount > 0 ? stored.fileCount : nil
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
