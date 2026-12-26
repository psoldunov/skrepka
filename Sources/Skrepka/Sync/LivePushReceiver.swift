import AppKit
import SkrepkaCore
import SkrepkaSync
import os

/// Puts content a peer pushed live onto this Mac's pasteboard, through the one
/// ``PasteService`` that owns it, so the write is neither captured again nor
/// attributed to Skrepka by other clipboard managers.
///
/// Never while the picker is open: the user is about to choose from a list, and
/// the item is in it already.
struct LivePushReceiver {
    /// Why a push was not written. Logged rather than shown: the user did not
    /// ask for this write and has nothing to do about it.
    private enum Refusal: String {
        case pickerOpen = "the picker was open"
        case nothingToWrite = "nothing in it could be put on this pasteboard"
        case notWritten = "the pasteboard had changed since, or refused it"
    }

    let pasteService: PasteService
    let isPickerVisible: () -> Bool

    /// Gets a push ready to write, which may mean saving its files first.
    ///
    /// - Returns: the write, or nil to decline. It looks at the picker again, and
    ///   leaves alone a pasteboard that has changed since this was called or
    ///   holds a copy the watcher has not seen yet.
    func prepare(
        _ meta: SyncClipMeta,
        payloads: [RepresentationKey: Data]
    ) async -> (@Sendable () async -> Void)? {
        guard !isPickerVisible() else { return refuse(.pickerOpen) }
        let changeCount = NSPasteboard.general.changeCount
        let row = PastePlan.Row(
            kind: ClipKind(rawValue: meta.kind) ?? .text,
            contents: ClipContents(
                payload: ClipPayload(representations: RepresentationKeyMap.utiKeyed(payloads)),
                fileURLs: []
            ),
            text: meta.preview,
            contentHash: meta.contentHash,
            isForeign: true
        )
        guard let items = await pasteService.items(for: row, style: .rich) else {
            return refuse(.nothingToWrite)
        }
        return { await write(items, sourceBundleID: meta.sourceBundleID, over: changeCount) }
    }

    /// Writes without pasting into whatever is frontmost, and to this Mac only:
    /// Universal Clipboard would relay it to another Mac, which would push it
    /// back as its own copy.
    private func write(_ items: [ClipPayload], sourceBundleID: String?, over changeCount: Int) async {
        guard !isPickerVisible() else {
            _ = refuse(.pickerOpen)
            return
        }
        let outcome = await pasteService.deliver(
            PasteService.Request(
                items: items,
                sourceBundleID: sourceBundleID,
                target: nil,
                shouldPaste: false,
                staysOnThisMac: true,
                mayWrite: { $1 && $0 == changeCount }
            )
        )
        if case .copiedOnly(.some) = outcome { _ = refuse(.notWritten) }
    }

    private func refuse(_ refusal: Refusal) -> (@Sendable () async -> Void)? {
        SkrepkaLog.sync.debug(
            "Did not put a live push on the pasteboard: \(refusal.rawValue, privacy: .public)"
        )
        return nil
    }
}
