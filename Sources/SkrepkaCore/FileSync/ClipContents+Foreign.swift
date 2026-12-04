import Foundation

extension ClipContents {
    /// What a row another device recorded may put on this clipboard.
    ///
    /// - Parameter preview: the row's text, written when nothing but file
    ///   references were held.
    /// - Returns: contents with no file reference and no file list.
    public func fromAnotherDevice(preview: String) -> ClipContents {
        ClipContents(
            payload: ClipPayload(
                representations: ForeignFileGuard.pasteable(payload.representations, preview: preview)),
            fileURLs: []
        )
    }

    /// Rebuilds a row's file references from its file list when the stored
    /// payload may be a peer's.
    ///
    /// A peer-learned row that this device later copies again gains a local file
    /// list but keeps the peer's payload, which is never rewritten. A row with a
    /// pin author may be such a row — see
    /// ``ForeignFileGuard/mayBeLearned(pinnedBy:fileURLStrings:)`` — so only the
    /// list, written by local captures alone, is believed.
    ///
    /// - Parameter pinnedBy: the stored author of the row's pin.
    /// - Returns: these contents, or for such a row with a file list, contents
    ///   whose only file references come from that list.
    func trustingOnlyFileList(pinnedBy: String?) -> ClipContents {
        guard pinnedBy != nil, let first = fileURLs.first else { return self }
        let listed = [PasteboardType.fileURL: Data(first.absoluteString.utf8)]
        return ClipContents(
            payload: ClipPayload(
                representations: ForeignFileGuard.withoutFileReferences(payload.representations)
                    .merging(listed) { _, local in local }),
            fileURLs: fileURLs
        )
    }
}
