import Foundation
import SkrepkaCore

/// Pasting a file row another device recorded, from the picker.
///
/// Split from ``AppCoordinator`` because it is one rule with its own reasons —
/// never the other machine's path — and the coordinator is the file every
/// feature touches.
extension AppCoordinator {
    /// The row as ``ForeignFilePasteboard`` needs it, or nil when the paste
    /// writes the stored payload as it is: a row this Mac recorded, anything
    /// that is not a file copy, or a paste as plain text, which is a request
    /// for the names and gets them from the row's text.
    func foreignFileRow(
        for item: ClipSummary,
        contents: ClipContents,
        style: PasteStyle
    ) -> ForeignFilePasteboard.Row? {
        guard style == .rich, item.kind.isFileSystemEntry,
            let origin = store.origin(for: item.id), origin.isForeign
        else { return nil }
        return ForeignFilePasteboard.Row(
            kind: item.kind,
            representations: contents.payload.representations,
            preview: item.text,
            contentHash: origin.contentHash,
            isForeign: true
        )
    }

    /// What a paste may write for `item`: another device's row without its
    /// file references, any other row as stored.
    ///
    /// - Parameters:
    ///   - item: the row being pasted.
    ///   - contents: what the store holds for it.
    /// - Returns: the contents to hand the paste service.
    func pasteableContents(for item: ClipSummary, contents: ClipContents) -> ClipContents {
        if store.origin(for: item.id)?.isForeign == false { return contents }
        return contents.fromAnotherDevice(preview: item.text)
    }

    /// The pasteboard items for `row`, or nil for none.
    nonisolated static func fileItems(
        for row: ForeignFilePasteboard.Row?,
        cache: FileCache?
    ) async -> [[String: Data]]? {
        guard let row else { return nil }
        return await ForeignFilePasteboard.items(for: row, cache: cache)
    }
}
