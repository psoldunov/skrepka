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
        var clip = ClipState(self, imageSize: imageSize, originDeviceID: origin)
        clip.createdAt = stored.createdAt
        clip.kind = stored.kind.rawValue
        clip.fileURLStrings = nil
        clip.fileCount = stored.fileCount > 0 ? stored.fileCount : nil
        let meta = clip.meta(
            contentHash: contentHash,
            representations: payloads.map { RepresentationDescriptor(key: $0, byteCount: $1.count) },
            localDeviceID: origin
        )
        return (meta, payloads)
    }
}
