import SkrepkaIPC

/// One picture the picker asks the daemon for: an entry's own, or one layer of
/// the stack a multi-file image entry leads with.
public struct PreviewTarget: Hashable, Sendable {
    /// The entry's content hash.
    public let hash: String
    /// Which file of the copied selection, from 0 in copy order, or nil for the
    /// entry's own picture.
    public let layer: UInt32?

    /// Names one picture.
    ///
    /// - Parameters:
    ///   - hash: The entry's content hash.
    ///   - layer: Which file of the selection, or nil for the entry's own.
    public init(hash: String, layer: UInt32? = nil) {
        self.hash = hash
        self.layer = layer
    }

    /// What ``ThumbnailCache`` and ``PreviewRequests`` file this picture under.
    var key: String { layer.map { "\(hash)#\($0)" } ?? hash }

    /// Asks `daemon` for this picture, at its default byte limit.
    ///
    /// - Parameter daemon: Who to ask.
    /// - Returns: The picture, or a document saying why there is none.
    /// - Throws: Whatever the call throws.
    func fetch(from daemon: any PickerDaemon) async throws -> PreviewDocument {
        guard let layer else { return try await daemon.preview(.hash(hash), maxBytes: 0) }
        return try await daemon.previewLayer(.hash(hash), index: layer, maxBytes: 0)
    }
}
