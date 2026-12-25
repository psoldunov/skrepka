import Foundation
import SkrepkaCore
import SkrepkaSync

extension HistoryStore {
    /// One stored copy as a peer is told about it, with its bytes.
    ///
    /// Describes the capture's own payload, with the stored row's timestamp,
    /// kind and file count. A type with no canonical media type is left out: no
    /// peer could read it.
    ///
    /// - Returns: nil when the store holds the item concealed, or no longer.
    func livePushOffer(
        of item: ClipItem,
        from device: SyncDeviceID
    ) -> (meta: SyncClipMeta, payloads: [RepresentationKey: Data])? {
        guard let stored = livePushSummary(for: item) else { return nil }
        var payloads: [RepresentationKey: Data] = [:]
        for (type, data) in item.payload.representations {
            guard let key = RepresentationKeyMap.key(forUTI: type) else { continue }
            payloads[key] = data
        }
        let meta = SyncClipMeta(
            contentHash: item.contentHash,
            kind: stored.kind.rawValue,
            preview: item.text,
            createdAt: stored.createdAt,
            isPinned: LWWRegister(
                value: item.isPinned, timestamp: stored.createdAt, deviceID: device),
            isConcealed: item.isConcealed,
            imageWidth: item.imageSize?.width,
            imageHeight: item.imageSize?.height,
            sourceBundleID: item.sourceBundleID,
            originDeviceID: device,
            representations: payloads.map {
                RepresentationDescriptor(key: $0.key, byteCount: $0.value.count)
            },
            fileCount: stored.fileCount > 0 ? stored.fileCount : nil
        )
        return (meta, payloads)
    }
}
