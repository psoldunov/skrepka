import AppKit
import CoreGraphics
import Foundation
import SkrepkaCore
import os

/// Puts an entry back on the pasteboard and, when permitted, pastes it into the
/// app that was frontmost before the picker opened.
@MainActor
struct PasteService {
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
    /// - `target` is the app that was frontmost when the picker opened.
    /// - `shouldPaste` is false when the user prefers to paste themselves.
    /// - `staysOnThisMac` keeps the write out of Universal Clipboard. A sync
    ///   write sets it: the content is already on every peer Skrepka syncs
    ///   with, and relaying it on to another Mac that runs Skrepka makes that
    ///   Mac capture it as a fresh copy and push it back — a loop that ends
    ///   with older content overwriting a newer clipboard. A paste the user
    ///   picked leaves it off, so it still reaches their other devices.
    /// - `fileItems` replaces `contents` for a file row another device
    ///   recorded: one dictionary per pasteboard item, from
    ///   ``ForeignFilePasteboard``. Nil writes `contents` as held.
    /// - `isConcealed` marks the write as sensitive again and keeps it out of
    ///   Universal Clipboard.
    struct Request {
        let contents: ClipContents
        let fileItems: [[String: Data]]?
        let plainText: String
        let style: PasteStyle
        let sourceBundleID: String?
        let target: NSRunningApplication?
        let shouldPaste: Bool
        let staysOnThisMac: Bool
        var isConcealed = false
    }

    /// Writes the request to the pasteboard and, when asked and still safe,
    /// sends ⌘V to its target.
    ///
    /// A cancelled sleep is ignored: ``PasteTargetCheck`` runs after it either way.
    ///
    /// - Parameter request: what to write and where to paste it.
    /// - Returns: whether it was pasted, or only copied and why.
    func deliver(_ request: Request) async -> Outcome {
        guard let writtenChangeCount = write(request) else {
            return .copiedOnly(reason: "Could not put the entry on the clipboard.")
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

    /// Replaces the general pasteboard's contents with the request's.
    ///
    /// - Parameter request: the content and how to mark it.
    /// - Returns: the change count of the contents written, or nil when the
    ///   pasteboard refused them. The count is the one the clear returned:
    ///   `writeObjects` keeps it, and reading it afterwards could pick up
    ///   another app's write.
    private func write(_ request: Request) -> Int? {
        let items = Self.pasteboardItems(for: request)
        if let head = items.first {
            Self.markSource(of: head, as: request.sourceBundleID)
            let concealedType = NSPasteboard.PasteboardType(PrivacyMarkers.concealedType)
            if request.isConcealed, !head.setData(Data(), forType: concealedType) {
                SkrepkaLog.paste.error("Could not mark the pasteboard entry as concealed.")
                return nil
            }
        }
        let changeCount: Int
        let pasteboard = NSPasteboard.general
        if request.staysOnThisMac || request.isConcealed {
            // `NSPasteboardContentsCurrentHostOnly`: "the pasteboard contents
            // should not be available to other devices" (`NSPasteboard.h`).
            // Clears the pasteboard as `clearContents()` does.
            changeCount = pasteboard.prepareForNewContents(with: .currentHostOnly)
        } else {
            changeCount = pasteboard.clearContents()
        }

        guard pasteboard.writeObjects(items) else {
            SkrepkaLog.paste.error("The pasteboard refused the entry.")
            return nil
        }
        return changeCount
    }

    /// The items one request writes, the one carrying the markers first.
    ///
    /// - Parameter request: the content and the paste style.
    /// - Returns: the foreign file items, or the payload followed by one item
    ///   per further file.
    private static func pasteboardItems(for request: Request) -> [NSPasteboardItem] {
        let isPlainText = request.style == .plainText
        // Pasting as plain text is a request for the names, not the files.
        if !isPlainText, let fileItems = request.fileItems, !fileItems.isEmpty {
            return fileItems.map(pasteboardItem)
        }
        // `forClipboard`: a local file row also stores its files' contents, up
        // to 32 MB under a private type no app reads, for sync to send.
        let effective =
            isPlainText
            ? request.contents.payload.plainTextOnly(request.plainText)
            : request.contents.payload.forClipboard
        let others = isPlainText ? [] : request.contents.additionalFileURLs
        return [pasteboardItem(effective.representations)] + others.map(pasteboardItem(forFileAt:))
    }

    /// One item holding every representation.
    ///
    /// - Parameter representations: data keyed by pasteboard type.
    /// - Returns: the item.
    private static func pasteboardItem(_ representations: [String: Data]) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        for (type, data) in representations {
            item.setData(data, forType: NSPasteboard.PasteboardType(type))
        }
        return item
    }

    /// nspasteboard.org convention: name the app the content came from, so
    /// other clipboard managers do not attribute restored content to Skrepka.
    private static func markSource(of item: NSPasteboardItem, as sourceBundleID: String?) {
        item.setString(sourceBundleID ?? "", forType: NSPasteboard.PasteboardType(PasteboardType.source))
    }

    /// One pasteboard item per file the payload is not already carrying, which
    /// is the shape a copy of several files arrives in and the only one that
    /// pastes back as several.
    ///
    /// `NSPasteboard.h` says so directly: the replacement it names for the
    /// deprecated `NSFilenamesPboardType` is "create multiple pasteboard items
    /// with NSPasteboardTypeFileURL".
    ///
    /// Which files those are is ``ClipContents/additionalFileURLs``, in
    /// `SkrepkaCore` where the payload and the list sit together and a test can
    /// reach it. All that is left here is the AppKit object.
    private static func pasteboardItem(forFileAt url: URL) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: NSPasteboard.PasteboardType(PasteboardType.fileURL))
        return item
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
