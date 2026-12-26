import AppKit
import CoreGraphics
import Foundation
import SkrepkaCore
import os

/// Puts an entry back on the pasteboard and, when permitted, pastes it into the
/// app that was frontmost before the picker opened.
@MainActor
struct PasteService {
    /// Makes every write, so that none is captured as a copy.
    let watcher: ClipboardWatcher
    /// Where the files a peer sent are written before they are pasted. Nil
    /// pastes such a row as its files' names.
    let fileCache: FileCache?

    /// `kVK_ANSI_V` from Carbon's `Events.h`.
    private static let virtualKeyV: CGKeyCode = 0x09
    /// Activation is asynchronous; posting ⌘V before the target is frontmost
    /// sends it to the wrong app. Measured to be reliable at this delay.
    private static let activationDelay = Duration.milliseconds(80)

    enum Outcome {
        case pasted
        case copiedOnly(reason: String?)
    }

    /// Everything one paste needs.
    ///
    /// - `items` come from ``items(for:style:)``.
    /// - `target` is the app that was frontmost when the picker opened.
    /// - `shouldPaste` is false when the user prefers to paste themselves.
    /// - `staysOnThisMac` keeps the write out of Universal Clipboard. A sync
    ///   write sets it: the content is already on every peer Skrepka syncs
    ///   with, and relaying it on to another Mac that runs Skrepka makes that
    ///   Mac capture it as a fresh copy and push it back — a loop that ends
    ///   with older content overwriting a newer clipboard. A paste the user
    ///   picked leaves it off, so it still reaches their other devices.
    /// - `isConcealed` marks the write as sensitive again and keeps it out of
    ///   Universal Clipboard.
    /// - `mayWrite` is asked right before the pasteboard is cleared, with the
    ///   current change count and whether the watcher has dealt with it.
    struct Request {
        let items: [ClipPayload]
        let sourceBundleID: String?
        let target: NSRunningApplication?
        let shouldPaste: Bool
        let staysOnThisMac: Bool
        var isConcealed = false
        let mayWrite: (_ changeCount: Int, _ isSeen: Bool) -> Bool
    }

    /// What became of one write to the pasteboard.
    private enum Write {
        case written(changeCount: Int)
        case refused
        case steppedAside
    }

    /// What `row` puts on this Mac's pasteboard, or nil when it has nothing to
    /// put there. Writes any files a peer sent with it first.
    ///
    /// Off the main actor: that is up to 32 MB of writes, and a peer's JPEG is
    /// decoded and re-encoded for the apps that read only PNG.
    @concurrent
    nonisolated func items(for row: PastePlan.Row, style: PasteStyle) async -> [ClipPayload]? {
        let plan = PastePlan(row, style: style) { bundle in
            guard let fileCache else { return [] }
            return try FileMaterializer.materialize(bundle, contentHash: row.contentHash, in: fileCache)
        }
        guard let plan, row.isForeign else { return plan?.items }
        return plan.items.map(PNGTranscode.completing)
    }

    /// Writes the request to the pasteboard and, when asked and still safe,
    /// sends ⌘V to its target.
    ///
    /// A cancelled sleep is ignored: ``PasteTargetCheck`` runs after it either way.
    ///
    /// - Parameter request: what to write and where to paste it.
    /// - Returns: whether it was pasted, or only copied and why.
    func deliver(_ request: Request) async -> Outcome {
        let writtenChangeCount: Int
        switch await write(request) {
        case .written(let changeCount): writtenChangeCount = changeCount
        case .refused: return .copiedOnly(reason: "Could not put the entry on the clipboard.")
        case .steppedAside:
            return .copiedOnly(
                reason: "The clipboard changed before the entry was ready, so it was left alone.")
        }

        guard request.shouldPaste else { return .copiedOnly(reason: nil) }
        guard AccessibilityPermission.isTrusted else {
            return .copiedOnly(reason: "Grant Accessibility permission to paste automatically.")
        }
        guard let target = request.target else {
            return .copiedOnly(reason: "Could not tell which app to paste into.")
        }

        target.activate(from: .current, options: [])
        try? await Task.sleep(for: Self.activationDelay)

        guard let keystroke = makeCommandV() else {
            return .copiedOnly(reason: "Could not send the paste keystroke.")
        }
        let currentChangeCount = NSPasteboard.general.changeCount
        let skipReason = PasteTargetCheck.skipReason(
            isTargetFrontmost: NSWorkspace.shared.frontmostApplication == target,
            writtenChangeCount: writtenChangeCount,
            currentChangeCount: currentChangeCount
        )
        if let skipReason { return .copiedOnly(reason: skipReason) }

        // `.cgSessionEventTap` rather than the HID tap: session-level posts land
        // in the active login session and are less likely to be reordered
        // against the activation that just happened.
        keystroke.down.post(tap: .cgSessionEventTap)
        keystroke.up.post(tap: .cgSessionEventTap)
        return .pasted
    }

    // MARK: - Pasteboard

    /// Replaces the general pasteboard's contents with the request's, if they
    /// may still be replaced.
    private func write(_ request: Request) async -> Write {
        let items = request.items.map(Self.pasteboardItem)
        if let head = items.first {
            Self.markSource(of: head, as: request.sourceBundleID)
            let concealedType = NSPasteboard.PasteboardType(PrivacyMarkers.concealedType)
            if request.isConcealed, !head.setData(Data(), forType: concealedType) {
                SkrepkaLog.paste.error("Could not mark the pasteboard entry as concealed.")
                return .refused
            }
        }
        return await watcher.makeOwnWrite { hasSeen in
            let pasteboard = NSPasteboard.general
            let current = pasteboard.changeCount
            guard request.mayWrite(current, hasSeen(current)) else { return (nil, .steppedAside) }
            // `NSPasteboardContentsCurrentHostOnly`: "the pasteboard contents
            // should not be available to other devices" (`NSPasteboard.h`).
            // Clears the pasteboard as `clearContents()` does. Either count is
            // the write's own: `writeObjects` keeps it, and reading it
            // afterwards could pick up another app's.
            let changeCount =
                request.staysOnThisMac || request.isConcealed
                ? pasteboard.prepareForNewContents(with: .currentHostOnly)
                : pasteboard.clearContents()
            guard pasteboard.writeObjects(items) else {
                SkrepkaLog.paste.error("The pasteboard refused the entry.")
                return (changeCount, .refused)
            }
            return (changeCount, .written(changeCount: changeCount))
        }
    }

    /// One item holding every representation.
    private static func pasteboardItem(_ payload: ClipPayload) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        for (type, data) in payload.representations {
            item.setData(data, forType: NSPasteboard.PasteboardType(type))
        }
        return item
    }

    /// nspasteboard.org convention: name the app the content came from, so
    /// other clipboard managers do not attribute restored content to Skrepka.
    private static func markSource(of item: NSPasteboardItem, as sourceBundleID: String?) {
        item.setString(sourceBundleID ?? "", forType: NSPasteboard.PasteboardType(PasteboardType.source))
    }

    // MARK: - Synthetic keystroke

    /// Builds the ⌘V press and release without posting them.
    ///
    /// - Returns: the two events, or nil when they could not be created.
    private func makeCommandV() -> (down: CGEvent, up: CGEvent)? {
        guard let source = CGEventSource(stateID: .combinedSessionState) else {
            SkrepkaLog.paste.error("Could not create a CGEventSource.")
            return nil
        }
        guard
            let keyDown = CGEvent(
                keyboardEventSource: source,
                virtualKey: Self.virtualKeyV,
                keyDown: true
            ),
            let keyUp = CGEvent(
                keyboardEventSource: source,
                virtualKey: Self.virtualKeyV,
                keyDown: false
            )
        else {
            SkrepkaLog.paste.error("Could not create the paste key events.")
            return nil
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        return (keyDown, keyUp)
    }
}

// MARK: - Where received files live

extension FileCache {
    /// `~/Library/Caches/<bundle id>` — the cache adds its own `files/` —
    /// or nil when the system names no caches folder.
    ///
    /// Caches rather than Application Support: every file here is a copy of
    /// bytes the history database also holds, so the system purging it costs
    /// one rewrite at the next paste.
    nonisolated static func application() -> FileCache? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let bundleID = Bundle.main.bundleIdentifier ?? "dev.soldunov.skrepka"
        return FileCache(root: caches.appending(path: bundleID, directoryHint: .isDirectory))
    }
}
