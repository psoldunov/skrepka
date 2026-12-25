import Foundation
import SkrepkaSync

extension ClipItem {
    /// This copy as a live push from `origin`: what a peer is told about it,
    /// and the bytes that go along.
    ///
    /// The bytes are this copy's own. The time, the kind and the file count are
    /// `stored`'s, because the history may have refined them.
    ///
    /// - Parameter stored: the row this copy was recorded as.
    /// - Returns: nil when it holds nothing another platform has a name for.
    package func livePush(
        storedAs stored: ClipSummary,
        from origin: SyncDeviceID
    ) -> (meta: SyncClipMeta, payloads: [RepresentationKey: Data])? {
        var payloads: [RepresentationKey: Data] = [:]
        for (type, bytes) in payload.representations {
            guard let key = RepresentationKeyMap.key(forUTI: type) else { continue }
            payloads[key] = bytes
        }
        guard !payloads.isEmpty else { return nil }
        let meta = SyncClipMeta(
            contentHash: contentHash,
            kind: stored.kind.rawValue,
            preview: text,
            createdAt: stored.createdAt,
            isPinned: LWWRegister(value: isPinned, timestamp: stored.createdAt, deviceID: origin),
            isConcealed: isConcealed,
            imageWidth: imageSize?.width,
            imageHeight: imageSize?.height,
            sourceBundleID: sourceBundleID,
            originDeviceID: origin,
            representations: payloads.map { RepresentationDescriptor(key: $0, byteCount: $1.count) },
            fileCount: stored.fileCount > 0 ? stored.fileCount : nil
        )
        return (meta, payloads)
    }
}
