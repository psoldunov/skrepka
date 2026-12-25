import AppKit
import Foundation
import SkrepkaCore
import SkrepkaSync
import os

/// Puts content a peer pushed live onto this Mac's pasteboard.
///
/// **Through `PasteService`, never through `NSPasteboard` directly.** There is
/// one place in this app that owns the pasteboard and it already exists; a
/// second write path is how the `org.nspasteboard.source` marker ends up set on
/// one and not the other, and other clipboard managers then attribute the
/// content to Skrepka.
///
/// **Never captured.** `PasteService` makes the write through
/// `ClipboardWatcher.makeOwnWrite(_:)`, so it is not re-recorded. (Linux's
/// writes are queued, which is why the daemon marks them as a handoff
/// instead.) Behind it, `SyncCoordinator.livePushGate` refuses to push the
/// content back if a capture of it gets through anyway.
///
/// **Kept on this Mac.** The write is marked current-host-only, so Universal
/// Clipboard does not relay it to another Mac — which, running Skrepka, would
/// capture it as its own copy and push it back.
@MainActor
struct LivePushReceiver {
    /// Why a push was not written. Logged rather than shown: the user did not
    /// ask for this write and has nothing to do about it.
    private enum Refusal: String {
        case pickerOpen = "the picker was open"
        case nothingToWrite = "nothing in it could be put on this pasteboard"
        case superseded = "something was copied or pushed since, or sync stopped"
    }

    private let pasteService: PasteService
    /// Whether the picker panel is on screen.
    ///
    /// A closure rather than a reference to the panel controller, so this type
    /// stays testable and does not reach into `AppCoordinator`'s private state.
    private let isPickerVisible: @MainActor () -> Bool

    init(pasteService: PasteService, isPickerVisible: @escaping @MainActor () -> Bool) {
        self.pasteService = pasteService
        self.isPickerVisible = isPickerVisible
    }

    /// Writes one received item, or declines and says why.
    ///
    /// **Never while the picker is open.** The user is looking at a list and
    /// about to choose from it; replacing the clipboard under them is the silent
    /// destructive failure design §11 warns about, and the item is in the list
    /// they are looking at anyway.
    ///
    /// `shouldPaste: false` and `target: nil` deliberately: a live push is a
    /// handoff of the clipboard, not a paste into whatever happens to be
    /// frontmost. Synthesising ⌘V here would type a peer's clipboard into the
    /// user's document.
    ///
    /// Called with the bytes that came inline, or — for an item over
    /// `SyncLimits.livePushInlineLimit` — with the bytes fetched straight
    /// after the push; see ``SyncCoordinator/receiveFetchedPush(_:payloads:)``.
    ///
    /// Nothing written names a path the peer chose — see ``PastePlan``.
    ///
    /// The picker is asked about again after materialising, since it may have
    /// opened meanwhile. The write stays on this Mac: Universal Clipboard would
    /// relay it to the user's other Macs, and one running Skrepka would capture
    /// it as its own copy and push it back out. It keeps the peer's source
    /// bundle identifier so another clipboard manager attributes it to that
    /// app; a Linux peer has none.
    ///
    /// **`claim` is asked after that work, immediately before the write.**
    /// Materialising and transcoding take a moment; a copy the user makes
    /// meanwhile, or sync being switched off, must win over a peer's push. A
    /// refused claim writes nothing, and files already materialised stay cached
    /// for a later paste from history.
    ///
    /// - Parameters:
    ///   - meta: the pushed row's metadata.
    ///   - payloads: the bytes pushed with it.
    ///   - claim: whether this push may still be written.
    func write(
        _ meta: SyncClipMeta,
        payloads: [RepresentationKey: Data],
        claim: @MainActor () -> Bool
    ) async {
        guard !isPickerVisible() else { return refuse(.pickerOpen) }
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
        guard !isPickerVisible() else { return refuse(.pickerOpen) }
        guard claim() else { return refuse(.superseded) }

        _ = await pasteService.deliver(
            PasteService.Request(
                items: items,
                sourceBundleID: meta.sourceBundleID,
                target: nil,
                shouldPaste: false,
                staysOnThisMac: true
            )
        )
    }

    private func refuse(_ refusal: Refusal) {
        SkrepkaLog.sync.debug(
            "Did not put a live push on the pasteboard: \(refusal.rawValue, privacy: .public)"
        )
    }
}
